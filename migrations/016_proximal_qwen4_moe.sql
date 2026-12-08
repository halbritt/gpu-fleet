-- Declare Qwen4-35B-A3B (MoE, GSQ-RCO IQ3_S) on proximal's single llama.cpp
-- slot. Owner-directed serving trial, 2026-12-07; alias and 262144 context set
-- 2026-12-08. The endpoint is unchanged; llama-27b.service now serves alias
-- qwen4-35b-a3b. This is a capability transition, not an additional slot.
--
-- The live row read qwen3.8-27b before this migration (migration 015 set
-- qwen3.6-ft; the 2026-08-14 change to qwen3.8-27b has no migration). The
-- WHERE clause does not depend on the previous value.
--
-- SCOPE: fleet_nodes desired state only. heartbeat_all discovers the served
-- model from /v1/models and writes gpu_slots; the served_model change bumps
-- the measured epoch. max_context is already 262144.
--
-- Rollback: restore the previous llama-27b override and apply a new
-- append-only migration setting both values back to qwen3.8-27b. Do not edit
-- or reverse this migration after it has been applied.

UPDATE fleet_nodes
SET served_model = 'qwen4-35b-a3b',
    probe_model = 'qwen4-35b-a3b'
WHERE node = 'proximal' AND slot_id = 0;
