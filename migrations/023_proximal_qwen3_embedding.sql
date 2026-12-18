-- Keep peecee for batch embeddings. The local interactive replica uses
-- the same Q8_0 weights, input budget, last pooling and L2 normalization.
INSERT INTO fleet_nodes
    (node, slot_id, endpoint_url, served_model, probe_model, latency_class, gpu_cmd, max_context)
VALUES
    ('proximal', 2, 'http://192.168.1.92:18086/v1', 'Qwen3-Embedding-0.6B',
     'embeddings', 'interactive', 'nvidia-smi', 4096);
