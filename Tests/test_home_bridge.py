"""Offline tests. Do not contact real accounts or LAN devices."""
import runpy
import sys
import unittest
from pathlib import Path
from types import SimpleNamespace as Obj
from unittest.mock import patch

bridge = runpy.run_path(str(Path(__file__).parents[1] / "NotchTriage" / "HomeBridge.txt"))
dispatch = bridge["dispatch"]


class HomeBridgeTest(unittest.TestCase):
    def test_import_excludes_unneeded_secrets(self):
        def rows(country):
            self.assertEqual(country, "cn")
            return [dict(did=1, token="a"*32, model="zhimi.airpurifier.mb3", localip="192.168.2.2"),
                    dict(did=2, token="b"*32, model="zhimi.airpurifier.mb3", localip="8.8.8.8"),
                    dict(did=3, token="c"*32, model="test.oven.v1", localip="192.168.2.5")]
        cloud = Obj(MiCloud=lambda *_: Obj(login=lambda: True, get_devices=rows))
        with patch.dict(sys.modules, micloud=cloud):
            items = dispatch(dict(brand="xiaomi", op="sync", user="example", password="dummy"))
        self.assertEqual(items[0]["token"], "a"*32)
        self.assertNotIn("token", items[1])
        self.assertNotIn("token", items[2])

    def test_only_allow_matching_model_and_commands(self):
        model = "zhimi.airpurifier.mb3"
        item = dict(id="1", detail=model, host="192.168.1.2", token="0"*32, kind="airpurifier")
        calls = []
        device = Obj(info=lambda: Obj(model=model), on=lambda: calls.append("on"),
                     status=lambda: Obj(is_on=True, aqi=12))
        with patch.dict(sys.modules, miio=Obj(AirPurifierMiot=lambda *_: device)):
            result = dispatch(dict(brand="xiaomi", op="turn_on", item=item))
            self.assertEqual(result[0]["state"], "on")
            with self.assertRaises(KeyError):
                dispatch(dict(brand="xiaomi", op="start", item=item))
            device.info = lambda: Obj(model="other")
            with self.assertRaises(ValueError):
                dispatch(dict(brand="xiaomi", op="turn_on", item=item))
        self.assertEqual(calls, ["on"])

    def test_petkit_sync_and_mode(self):
        calls = []
        class Session:
            async def __aenter__(self): return self
            async def __aexit__(self, *_): pass

        class Client:
            def __init__(self, user, password, session, region):
                calls.append(region)
            async def get_petkit_data(self):
                return Obj(feeders={1: Obj()}, litter_boxes={2: Obj()},
                           water_fountains={3: Obj(device_detail={"name": "Fountain"})})
            async def control_water_fountain(self, water_fountain, command):
                calls.append(command)

        modules = {"aiohttp": Obj(ClientSession=Session), "petkitaio": Obj(PetKitClient=Client),
                   "petkitaio.constants": Obj(W5Command=Obj(SMART="smart"))}
        with patch.dict(sys.modules, modules):
            req = dict(brand="petkit", user="example", password="dummy")
            items = dispatch(dict(req, op="sync"))
            self.assertEqual(len(items), 3)
            self.assertEqual(items[-1]["name"], "Fountain")
            dispatch(dict(req, op="smart", item=items[-1]))
            with self.assertRaises(ValueError):
                dispatch(dict(req, op="feed"))
        self.assertEqual(calls, ["China", "China", "smart"])


if __name__ == "__main__":
    unittest.main()
