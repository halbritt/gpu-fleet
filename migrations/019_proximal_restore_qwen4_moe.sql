-- Restore the GSQ-RCO IQ3_S deployment on proximal (llama-server.service).
-- The heartbeat discovers the new model and graduates the existing slot.
UPDATE fleet_nodes
SET served_model = 'qwen4-35b-a3b',
    probe_model = 'qwen4-35b-a3b',
    max_context = 262144
WHERE node = 'proximal' AND slot_id = 0;
