from app.services.advisory_presentation import source_direction
from app.utils.geo_utils import destination_point
from app.services.guidance_service import resolve_decisions
from app.utils.time_utils import utc_now, utc_iso
from datetime import timedelta
import pytest


def at(bearing, distance, heading=90, speed=30):
    lat, lon = destination_point(9.5, 77.5, bearing, distance)
    return source_direction(9.5, 77.5, heading, speed, lat, lon)


def test_direction_is_descriptive_and_conservative():
    assert at(270, 150) == "BEHIND"
    assert at(90, 150) == "AHEAD"
    assert at(0, 150) == "NORTH"
    assert at(270, 150, speed=0) == "WEST"
    assert at(270, 45) == "UNKNOWN"
    assert at(45, 150, speed=0) == "UNKNOWN"
    assert source_direction(float("nan"), 77, 90, 20, 9, 77) == "UNKNOWN"


def test_conflicting_missions_never_share_direction():
    now = utc_now()
    decisions = [
        {"emergency_id": i, "valid_until": utc_iso(now + timedelta(seconds=5)),
         "payload": {"action": "MOVE_LEFT_WHEN_SAFE", "distance_m": 150,
                     "eta_seconds": 10, "source_direction": "BEHIND"}}
        for i in ["AMB001", "AMB002"]
    ]
    result = resolve_decisions(decisions, now)
    assert result["payload"]["source_direction"] == "UNKNOWN"
    assert result["payload"]["action"] == "GENERAL_WARNING"


@pytest.mark.asyncio
@pytest.mark.parametrize("emergency_type", ["AMBULANCE", "FIRE", "POLICE"])
async def test_citizen_awareness_dispatch_is_not_a_vehicle_obstruction(isolated_db, emergency_type):
    from fastapi.testclient import TestClient
    from app.main import app
    with TestClient(app) as client:
        for ident, bearing, distance in [("CIT-A", 90, 150), ("CIT-B", 270, 150), ("CIT-C", 0, 150)]:
            lat, lon = destination_point(9.5, 77.5, bearing, distance)
            response = client.post("/api/vehicles/register", json={
                "vehicle_id": ident, "latitude": lat, "longitude": lon, "heading": 270,
                "speed_kmh": 0, "participant_mode": "CITIZEN"})
            assert response.status_code == 200
        assert client.post("/api/emergency/start", json={
            "emergency_id": "FIRE01", "emergency_type": emergency_type, "latitude": 9.5,
            "longitude": 77.5, "heading": 90, "speed_kmh": 40}).status_code == 200
        alert = client.get("/api/alerts/CIT-A").json()
        assert alert["current_action"] == "GENERAL_WARNING"
        assert alert["active_alert"]["obstruction_score"] == 0
        assert alert["active_alert"]["emergency_type"] == emergency_type
        assert client.get("/api/alerts/CIT-B").json()["current_action"] == "NO_ALERT"
        assert client.get("/api/alerts/CIT-C").json()["current_action"] == "NO_ALERT"
        assert client.get("/api/vehicles/nearby", params={"latitude": 9.5, "longitude": 77.5}).json()["count"] == 0
        lat, lon = destination_point(9.5, 77.5, 90, 4)
        update = client.post("/api/emergency/FIRE01/update", json={"latitude": lat,
            "longitude": lon, "heading": 90, "speed_kmh": 40}).json()
        assert update["summary"]["citizen_advisory_count"] == 1
        assert update["summary"]["nearby_count"] == 0 and update["summary"]["obstructing_count"] == 0
        assert update["evaluations"] == []
