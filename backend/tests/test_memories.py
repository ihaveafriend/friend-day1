def test_memories_crud(client):
    empty = client.get("/api/memories")
    assert empty.status_code == 200
    assert empty.json() == []

    created = client.post(
        "/api/memories",
        json={"text": "明天上午先跑通 TestFlight 内部包", "source": "手表", "kind": "voice_memory"},
    )
    assert created.status_code == 200
    memory_id = created.json()["id"]
    assert created.json()["text"].startswith("明天上午")

    listed = client.get("/api/memories").json()
    assert len(listed) == 1
    assert listed[0]["id"] == memory_id

    deleted = client.delete(f"/api/memories/{memory_id}")
    assert deleted.status_code == 200
    assert client.get("/api/memories").json() == []


def test_delete_missing_memory(client):
    response = client.delete("/api/memories/missing")
    assert response.status_code == 404


def test_empty_memory_rejected(client):
    response = client.post("/api/memories", json={"text": "   "})
    assert response.status_code == 400
