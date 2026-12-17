-- Deploy the embedding-aware puller and picker before enabling this row.
-- GPU telemetry follows the two existing Windows slots. Requests use the LAN.
INSERT INTO fleet_nodes
    (node, slot_id, endpoint_url, served_model, probe_model, latency_class, gpu_cmd, max_context)
VALUES
    ('peecee', 2, 'http://192.168.1.118:18086/v1', 'Qwen3-Embedding-0.6B',
     'embeddings', 'batch', 'ssh -o BatchMode=yes peecee nvidia-smi', 4096);
