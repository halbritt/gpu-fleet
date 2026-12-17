-- Deploy the rerank probe and exact-model picker before enabling this slot.
-- Measured with a 4352-token context, allowing 4096 tokens plus the template.
INSERT INTO fleet_nodes
    (node, slot_id, endpoint_url, served_model, probe_model, latency_class, gpu_cmd, max_context)
VALUES
    ('peecee', 3, 'http://192.168.1.118:18087/v1', 'Qwen3-Reranker-0.6B',
     'rerank', 'batch', 'ssh -o BatchMode=yes peecee nvidia-smi', 4096);
