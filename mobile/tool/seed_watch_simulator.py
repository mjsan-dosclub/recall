#!/usr/bin/env python3
"""Seed disposable, local Watch simulator data for screen/queue checks only.

This does not test live WatchConnectivity or write to Recall's backend.
Run after installing the simulator app, with it stopped:
  python3 tool/seed_watch_simulator.py WATCH_SIMULATOR_UDID [--signed-out]
"""
import json
from pathlib import Path
import subprocess
import sys
from datetime import datetime, timedelta, timezone

if len(sys.argv) < 2:
    raise SystemExit('Usage: seed_watch_simulator.py WATCH_SIMULATOR_UDID [--signed-out]')
device = sys.argv[1]
container = subprocess.run(['xcrun', 'simctl', 'get_app_container', device,
    'com.touchmarkdes.recall.watchkitapp', 'data'], capture_output=True, text=True, check=True).stdout.strip()
folder = Path(container) / 'Library/Application Support/RecallWatch'
folder.mkdir(parents=True, exist_ok=True)
ist = timezone(timedelta(hours=5, minutes=30))
now = datetime.now(ist)
noon = now.replace(hour=12, minute=0, second=0, microsecond=0)
def iso(date):
    return date.astimezone(timezone.utc).isoformat().replace('+00:00', 'Z')
def action(id, title, due, timed=True):
    return dict(id=id, title=title, contactName='Arumugam', dueAt=iso(due),
        alertAt=iso(due-timedelta(minutes=15)) if timed else None, timeSpecified=timed)
signed_out = '--signed-out' in sys.argv
snapshot = dict(version=1, revision=int(now.timestamp()*1000),
    accountId=None if signed_out else 'simulator-demo', epoch=None if signed_out else 'simulator-session',
    actions=[] if signed_out else [
        action('today', 'Prepare presentation with Arumugam', noon),
        action('date-only', 'Follow up about the property documents', noon, False),
        action('upcoming', 'Discuss tomorrow’s project proposal and confirm next steps', noon+timedelta(days=1)),
        action('long', 'Discuss the proposal document, the project timeline, the pending issues and the presentation with Arumugam. Keep every detail available while scrolling, including this final sentence.', noon),
    ], receipts=[], updatedAt=now.timestamp())
(folder / 'watch.json').write_text(json.dumps(dict(snapshot=snapshot, pending=[], draft='')))
print('Seeded disposable simulator fixture:', folder)
