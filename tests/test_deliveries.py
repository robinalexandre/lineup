import json

import pytest

from lineup_agent.tools import ToolError
from lineup_agent.tools.deliveries import Deliveries, build_delivery_tools


async def test_a_parcel_is_noted_updated_and_forgotten_a_week_after_delivery(tmp_path, ctx):
    now = [1_000_000.0]
    deliveries = Deliveries(tmp_path / "d.json", clock=lambda: now[0])
    note, listing = build_delivery_tools(deliveries)

    noted = await note.handler(
        {"item": "Desk lamp", "shop": "Lumen", "carrier": "FastPost", "expected": "2026-10-24"},
        ctx,
    )
    await note.handler(
        {"id": noted["noted"], "status": "pickup_ready", "pickup": "Corner shop"}, ctx
    )
    parcels = (await listing.handler({}, ctx))["deliveries"]

    assert parcels == [
        {
            "id": noted["noted"],
            "status": "pickup_ready",
            "item": "Desk lamp",
            "shop": "Lumen",
            "carrier": "FastPost",
            "expected": "2026-10-24",
            "pickup": "Corner shop",
        }
    ]
    assert listing.taints and not note.needs_clean_turn

    await note.handler({"id": noted["noted"], "status": "delivered"}, ctx)
    now[0] += 8 * 86400
    assert (await listing.handler({}, ctx))["deliveries"] == []


async def test_bad_notes_are_refused(tmp_path, ctx):
    note, _ = build_delivery_tools(Deliveries(tmp_path / "d.json"))
    with pytest.raises(ToolError, match="item is required"):
        await note.handler({"carrier": "UPS"}, ctx)
    with pytest.raises(ToolError, match="status is one of"):
        await note.handler({"item": "x", "status": "lost"}, ctx)
    with pytest.raises(ToolError, match="No parcel"):
        await note.handler({"id": "nope", "status": "delivered"}, ctx)


async def test_a_parcel_already_noted_is_updated_not_added_twice(tmp_path, ctx):
    note, listing = build_delivery_tools(Deliveries(tmp_path / "d.json"))
    first = await note.handler({"item": "Kite 5 m", "shop": "Surf Shop", "tracking": "6A123"}, ctx)

    by_tracking = await note.handler({"tracking": "6a 123", "status": "shipped"}, ctx)
    by_item = await note.handler(
        {"item": "kite 5 M", "shop": "SURF SHOP", "pickup": "Corner shop"}, ctx
    )
    other = await note.handler({"item": "Kite 5 m", "shop": "Sports Store"}, ctx)

    assert by_tracking == by_item == first
    assert other != first
    parcels = (await listing.handler({}, ctx))["deliveries"]
    assert len(parcels) == 2
    assert parcels[0]["status"] == "shipped" and parcels[0]["pickup"] == "Corner shop"


async def test_a_tracking_number_read_opens_no_page_and_the_tool_says_so(tmp_path, ctx):
    note, listing = build_delivery_tools(Deliveries(tmp_path / "d.json"))
    await note.handler({"item": "Lamp", "carrier": "FastPost", "tracking": "40302010"}, ctx)
    ctx.leaks.add(json.dumps(await listing.handler({}, ctx)))  # as the agent keeps results

    with pytest.raises(ToolError, match="repeats the number 40302010"):
        ctx.keep_in("https://fastpost.example/track/40302010", "address")
    assert "never opens with a tracking number" in listing.description
