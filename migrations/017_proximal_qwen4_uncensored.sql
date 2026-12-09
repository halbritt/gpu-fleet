-- Declare dealignai Qwen4-35B-A3B-UNCENSORED Q4_K_M on proximal's single
-- llama.cpp slot. Owner-directed, 2026-12-08. The endpoint is unchanged;
-- llama-27b.service serves alias qwen4-35b-a3b-uncensored at 32768 context
-- (the largest that stays fully on the 24 GiB card with this quant).
--
-- SCOPE: fleet_nodes desired state only. heartbeat_all discovers the served
-- model and writes gpu_slots; the served_model and max_context changes bump
-- the measured epoch.
--
-- Rollback: restore the previous llama-27b override and apply a new
-- append-only migration (qwen4-35b-a3b, max_context 262144). Do not edit or
-- reverse this migration after it has been applied.

UPDATE fleet_nodes
SET served_model = 'qwen4-35b-a3b-uncensored',
    probe_model = 'qwen4-35b-a3b-uncensored',
    max_context = 32768
WHERE node = 'proximal' AND slot_id = 0;
