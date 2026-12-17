import io
import json

import heartbeat


def test_rerank_probe_requires_correct_model_and_finite_ordered_results(monkeypatch):
    best = {"index": 1, "relevance_score": 0.9}
    other = {"index": 0, "relevance_score": 0.1}
    response = {"model": "rank", "results": [best, other]}

    def request(req, timeout):
        assert timeout == 2 and req.full_url == "http://example/v1/rerank"
        body = json.loads(req.data)
        assert "model" not in body and len(body["documents"]) == 2
        return io.BytesIO(json.dumps(response).encode())

    monkeypatch.setattr(heartbeat.urllib.request, "urlopen", request)
    probe = heartbeat.rerank_probe
    assert probe("http://example/v1/", "rank", 2)[0]
    assert not probe("http://example/v1", "wrong", 2)[0]
    for bad in ([], [best], [other, best], [best, best], [{}, other],
                [dict(best, relevance_score=float("inf")), other],
                [dict(best, relevance_score=0.1), other]):
        response["results"] = bad
        assert not probe("http://example/v1", "rank", 2)[0]
