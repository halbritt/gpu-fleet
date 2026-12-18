-- Match the peecee Q8 reranker and allow explicit selection of the local
-- interactive replica. Keep slot 0 dedicated to Qwen4 chat.
INSERT INTO fleet_nodes
    (node, slot_id, endpoint_url, served_model, probe_model, latency_class, gpu_cmd, max_context)
VALUES
    ('proximal', 1, 'http://192.168.1.92:18087/v1', 'Qwen3-Reranker-0.6B',
     'rerank', 'interactive', 'nvidia-smi', 4096);
