import io
import json

import heartbeat


def test_embedding_probe_validates_model_and_vector(monkeypatch):
    response = {"model": "embed", "data": [{"embedding": [1, 0.1]}]}

    def request(req, timeout):
        assert timeout == 2
        assert req.full_url == "http://example/v1/embeddings"
        assert json.loads(req.data) == {"model": "embed", "input": "ping"}
        return io.BytesIO(json.dumps(response).encode())

    monkeypatch.setattr(heartbeat.urllib.request, "urlopen", request)
    probe = heartbeat.embedding_probe
    assert probe("http://example/v1/", "embed", 2)[0]
    response["model"] = "wrong"
    assert not probe("http://example/v1", "embed", 2)[0]
    response["model"] = "embed"
    for data in ([], [{}], [{"embedding": [0]}], [{"embedding": [float("nan")]}]):
        response["data"] = data
        assert not probe("http://example/v1", "embed", 2)[0]
