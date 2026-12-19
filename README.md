# gpu-fleet

A registry spine for a **dynamic, extensible, multi-host GPU fleet** that serves
a local-first AI stack (interactive voice, divergent-ideation, ingest, …).

The core idea, from a divergent-ideation run on the design: **there is no router.**
A Postgres heartbeat table + one `SELECT … FOR UPDATE SKIP LOCKED` query *is* the
discovery plane, the load-balancer, and the work-queue — no central daemon, no
single point of failure.

## Model

- A node **joins** the fleet by heartbeating a `gpu_slots` row; it **leaves** by
  going silent (a stale heartbeat ages it out of the `live_slots` view). Join,
  leave, and crash are the same self-healing event.
- **Liveness is a real decode-probe** (a 1-token completion), not an HTTP
  `/health` 200 — a wedged model loop serves 200s while failing to decode.
  While a consumer lease is active, the heartbeat uses GPU reachability instead
  so its diagnostic request cannot queue behind real work on a single-slot
  server and falsely fence the holder. Decode verification resumes on the first
  unleased tick.
- For a pull-driven embedding server, declare the HTTP base ending in `/v1`
  and set `probe_model='embeddings'`. The puller posts a short input to
  `/embeddings` when idle and verifies the model and a finite, nonzero vector.
  The picker requires an explicit model for these slots to keep them out of
  chat fan-out. Deploy the updated picker and restart the puller before
  applying migration 020. The peecee service uses the LAN directly.
  Windows GPU telemetry follows the existing peecee polling configuration.
- A pull-driven reranker uses `probe_model='rerank'` and the same exact-model
  routing rule. The idle probe posts two documents to `/v1/rerank` and checks
  the returned model, document order and finite relevance scores. The puller
  skips scoring during a consumer lease. Deploy the updated picker and restart
  the puller before applying migration 021 for peecee slot 3.
- **Embedding and reranker slots are shared** (owner decision, 2026-12-17).
  They are long-running services that stay loaded, and their servers queue
  short requests. A standing consumer calls the endpoint directly, without a
  lease, and other work must expect that traffic. A lease on one of these slots
  does not exclude direct callers. It only keeps two leased bulk jobs apart and
  stops the idle probe. Do not stop or unload these services to make room for
  other work. The rule that forbids an unleased endpoint call still applies to
  every other slot.

  | Shared slot | Endpoint | Direct consumers |
  |---|---|---|
  | `Qwen3-Embedding-0.6B`, peecee slot 2 | `http://192.168.1.118:18086/v1` | Missive search and ingest, AI Newsroom feedback and clustering, Cairn (backup) |
  | `Qwen3-Embedding-0.6B`, proximal slot 2 | `http://192.168.1.92:18086/v1` | Interactive replica (migration 023), Cairn (primary), Missive query failover |
  | `Qwen3-Reranker-0.6B`, peecee slot 3 | `http://192.168.1.118:18087/v1` | Missive and AI Newsroom (primary), Cairn (shared) |
  | `Qwen3-Reranker-0.6B`, proximal slot 1 | `http://192.168.1.92:18087/v1` | Missive and AI Newsroom failover, Cairn (shared, first on ties) |

  This table lists the direct consumers known on that date. Add a consumer
  here when it starts to call a shared slot directly.
- **Addressing is by capability** (`served_model`, `vram_free_mib`,
  `latency_class`, `nvlink_domain`), never by host identity. NVLink pairs share
  an `nvlink_domain` tag and act as one larger tensor-parallel slot.
- **Mechanism here, policy in the consumer.** The table knows only what exists
  and whether it is alive. Each consumer (di, praxis, ingest) carries its own
  policy and claims with its own `pick`.
- **Non-LLM capabilities.** A slot need not be an OpenAI decode endpoint. Set
  `probe_model = '-'` (sentinel; also `none`/`gpu-only`) and the heartbeat treats
  **GPU reachability** (nvidia-smi) as liveness — it skips the decode-probe, which
  for a non-LLM job would needlessly load a model and fight it for VRAM. Example:
  `served_model = 'marker'` on peecee (GPU document→markdown via surya); consumers
  request the `marker` capability, resolve the host from the `ssh://…` endpoint,
  and run the conversion bridge.

## Tables

- `gpu_slots` — the directory (one row per node × endpoint × slot). Carries the
  lease columns (`capacity`, `lease_id`, `lease_holder`, `lease_expires`,
  `lease_epoch`) and the lifecycle columns (`status`, `probe_streak`, `gpu_uuid`,
  `boot_epoch`).
- `live_slots` — view: `alive` AND heartbeat fresher than 45 s.
- `routable_slots` — view: `live_slots` AND `status='routable'` (the set consumers
  actually route to; a slot is verified-before-leasable).
- `fleet_meta` — single-row table holding the global puller-lease (so the
  heartbeat driver is peer-runnable, not pinned to one host).

## Usage

```bash
# Fresh database: apply the complete migration chain in lexical order.
for migration in migrations/[0-9][0-9][0-9]_*.sql; do
    psql -v ON_ERROR_STOP=1 -d gpu_fleet -f "$migration" || exit
done

# a node heartbeats itself (interactive, local nvidia-smi):
python3 heartbeat.py --node proximal --endpoint http://localhost:8081/v1 \
    --served-model qwen3.6-35b-a3b --latency-class interactive --max-context 262144 \
    --interval 15

# proximal-driven heartbeat for a node that can't self-report yet (Windows desktop):
python3 heartbeat.py --node peecee --endpoint http://peecee:11434/v1 \
    --served-model qwen3-vl:8b --probe-model ollama-ondemand \
    --latency-class batch --max-context 32768 \
    --gpu-cmd "ssh -o BatchMode=yes peecee nvidia-smi"

# a consumer claims slots by capability (di fan-out width K):
python3 pick_slot.py --latency-class batch -k 4 --json

# run one arbitrary command while holding an exact-model lease. The two tokens
# are replaced directly in argv (no shell evaluation); GPU_FLEET_* metadata is
# also exported to the child process.
bin/gpu-fleet-run --model qwen3.6-35b-a3b --max-context 32768 --job trial-01 -- \
    python3 -c 'import sys; print(sys.argv[1:])' \
    @@GPU_FLEET_SERVED_MODEL@@ @@GPU_FLEET_ENDPOINT_URL@@
```

`gpu-fleet-run` picks and claims in one transaction, renews every 15 seconds,
and releases when the child exits. Lease loss or a registry error is fail-closed:
the child's process group is stopped before the fenced release, and the runner
exits 75. There is no direct-endpoint fallback or automatic replay. Child exit
codes are otherwise preserved (signal exits use `128 + signal`); a caller-set
timeout exits 124. As with the fleet's existing client-side deadman, uncatchable
runner death cannot run cleanup: the lease record expires after 45 seconds, but
`SIGKILL` can leave child processes behind for an operator to reap.

`di-fleet` uses the same lease requirement. If no slot can be claimed, it
refuses an unleased localhost fallback and exits 75.

`whisper-stt-lease` ([RFC 0006](docs/rfc/0006-whisper-stt-lease-holder.md)) is
the standing-SERVICE counterpart: `whisper-stt.service` on proximal holds an
exclusive lease on its own llama slot row for as long as STT is hot (ExecStartPre
acquire / companion renew unit / ExecStopPost release, `systemd/`), so the
whisper-vs-llama OOM collision on the shared 3090 becomes a scheduling skip in
both directions — `pick` skips the leased slot, and a whisper start under a live
fleet lease defers (exit 75, systemd retries) until it drains. Unlike
`gpu-fleet-run` it degrades OPEN when the registry cannot offer the slot at all:
praxis's voice intake is never hostage to a dark registry, which is collision-safe
because fleet consumers can only be scheduled through that same registry.

## Install (autonomous — no human intervention)

```bash
# Fresh database only. Existing installations apply only new migrations.
for migration in migrations/[0-9][0-9][0-9]_*.sql; do
    psql -v ON_ERROR_STOP=1 -d gpu_fleet -f "$migration" || exit
done

# heartbeat driver as a self-restarting user service (survives reboot via linger):
cp systemd/gpu-fleet-heartbeat.service ~/.config/systemd/user/
systemctl --user daemon-reload && systemctl --user enable --now gpu-fleet-heartbeat

# di auto-routes onto a live batch slot (no manual endpoint):
cp bin/di-fleet ~/.local/bin/ && chmod +x ~/.local/bin/di-fleet
cp bin/gpu-fleet-run ~/.local/bin/ && chmod +x ~/.local/bin/gpu-fleet-run
di-fleet "your problem" --json
```

Declare a pull-driven node with the next append-only migration, not a live
one-off `UPDATE` or `INSERT`:
```sql
INSERT INTO fleet_nodes (node, endpoint_url, served_model, latency_class, gpu_cmd, max_context, nvlink_domain)
VALUES ('quad-a', 'http://quad:8081/v1', 'qwen3.6-35b-a3b', 'batch',
        'ssh -o BatchMode=yes quad nvidia-smi', 262144, 'quad-pair-0');
```
After that migration is applied, the puller measures the node on its next tick.
A trusted push node can instead self-register through its first heartbeat. A
node that goes silent ages out of `live_slots` automatically.

Windows nodes are pull-only (RFC 0002) — the full onboarding process (PowerShell +
OpenSSH remote management, probe-mode choice, measurement discipline, the join
migration) is in [docs/adding-a-windows-node.md](docs/adding-a-windows-node.md).

## Scope — done vs later

**v1 spine (done):** directory table, decode-probe heartbeat, capability `pick`
with `SKIP LOCKED`, 45 s TTL membership, interactive/batch classes, **concurrent
fast-fail probing** (nodes probed in parallel and each row committed the moment
its probe lands, so one slow/black-hole node can't stall the tick and age the
healthy nodes out of `live_slots`), **`di` K-fan-out** (`di-fleet` shards di's
`--frames` across every live MoE slot, runs one `di` subprocess per endpoint
concurrently, fails a dead shard over to a surviving slot so no branch is lost,
and merges the per-shard RunResults into one `di --json`-compatible result), and
**load-aware liveness for shared on-demand nodes** (`probe_model='ollama-ondemand'`:
WARM when the model is already resident, COLD/LOADABLE when the card has the
headroom to load it on demand, NOT-LOADABLE — aged out of `live_slots` — when
marker owns the GPU; so di never routes to a peecee that can't actually serve and
the heartbeat never force-loads a model onto a shared card).

**v2 implemented core (see the [RFC status manifest](docs/rfc/README.md) for
deferred slices):**

- **Exclusive slot leases** ([RFC 0001](docs/rfc/0001-exclusive-slot-leases.md),
  migration 007). K-fan-out claims are exclusive, not advisory: a slot is held by
  exactly one consumer for a self-renewing 45 s TTL evaluated entirely by Postgres;
  **capacity is derived** from live leases (no mutable counter, no reaper); a
  crashed consumer's lease expires autonomously and a zombie is fenced by
  `lease_id`. `di-fleet` claims/renews/releases per shard and terminates its
  in-flight child as soon as a failed renew or registry exception is observed.
  This client-side deadman does not create a hard happens-before edge against a
  successor claim.
- **Stale-router epoch fencing** ([RFC 0003](docs/rfc/0003-stale-router-epoch-fencing.md),
  migration 008). A slot bumps `epoch` on a routing-relevant change
  (`served_model`/`endpoint_url`/`max_context`/`nvlink_domain`); a holder's lease
  renew is fenced to the `lease_epoch` it routed against, so a mid-flight config
  change forces a re-pick. Discovery is **sticky** (the last good `served_model` is
  cached) so a transient probe failure can't flap the model and evict a healthy
  job. VRAM/util churn never bumps epoch.
- **Zero-touch node lifecycle** ([RFC 0002](docs/rfc/0002-zero-touch-node-lifecycle.md),
  migration 009). **Registration = the first heartbeat** (no manual INSERT). A new
  slot enters `status='unverified'` and graduates `unverified→probationary→routable`
  only after N DB-stamped passing probes — **capability is measured, not declared**
  (`gpu_uuid` identity, demote-on-flap, route only the measured throughput). A
  **peer-runnable puller-lease** (`fleet_meta`, deadman TTL) lets any Linux node
  drive the fleet, removing the proximal SSH-driver SPOF; a per-boot monotonic
  `boot_epoch` ratchet refuses replayed/split-brain writes. Routing reads
  `routable_slots`.
- **Probe-anchored capacity** ([RFC 0005](docs/rfc/0005-exporter-capacity-signal.md),
  migration 010). The companion schema, freshness decay, request-aware pick and
  claim predicates, writer isolation, and test seams ship. Production exporter
  and per-PID collectors are not wired; absent telemetry degrades to the legacy
  measured slot value.
- **Declaration versus measurement boundary**
  ([ADR 0001](docs/adr/0001-declaration-measurement-boundary.md)). Owner intent
  stays declared, observations stay measured, and observers do not manufacture
  leases.

**Next:**

- **Quad-server NVLink onboarding** ([RFC 0004](docs/rfc/0004-quad-server-nvlink-onboarding.md))
  — NVLink-pair domains launched as one tensor-parallel endpoint. **Blocked on
  hardware**; owed a follow-up `/adhd` pass when the quad-server arrives.
- **Multi-node puller deploy** — run the (already-shipped) peer-runnable driver on
  ≥ 2 Linux nodes, with push opt-in for the trusted quad-server, to operationally
  retire the proximal SSH SPOF. Waits on a second Linux node.
- **Deferred follow-ups** — tracked in Plane project `GPUFLE` (soft-reservation herd flag;
  `capacity>1` `slot_leases` table; HTTP-only peecee liveness; EWMA trust score;
  deeper periodic canary probe; contract migration to drop `free_slots`).

The v2 RFCs were prepared via `/adhd` (each carries a falsifiable gate) and live in
[`docs/rfc/`](docs/rfc/).
