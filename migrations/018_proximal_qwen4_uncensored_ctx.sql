-- proximal slot 0 (qwen4-35b-a3b-uncensored): max_context 32768 -> 98304.
-- Owner-directed follow-up to 017 on 2026-12-08: the service dropped the MTP
-- draft head, which frees the VRAM for a 98304-token context (measured fully
-- resident). SCOPE: fleet_nodes desired state only.
--
-- Rollback: a new append-only migration. Do not edit this one after it has
-- been applied.

UPDATE fleet_nodes
SET max_context = 98304
WHERE node = 'proximal' AND slot_id = 0;
