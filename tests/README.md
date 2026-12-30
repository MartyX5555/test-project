# ACE in-game tests

`py tests/run.py [--reload] [unit countermeasures cookoff flight stand]`

Needs a local dedicated server with RCON that mounts this addon (see the top of `run.py`).
The map is reloaded with `--reload`; use it after editing files under `lua/ace/content`, which autorefresh may miss.

| Suite | Covers |
|---|---|
| `unit` | rail seeker, track gate, IRCCM, radar/SARH/ARH/RWR, rack destroy and repair, chaff, lock and datalink rules, emitter registry, jamming, supply crate reload bonus |
| `countermeasures` | real flare and chaff rounds: heat fade, lifetime, blasts skip them |
| `cookoff` | destroying a rack with a loaded missile |
| `flight` | real shots at a flying target, clean and with decoys, and one per ported guidance (`INFO` rows are balance data, not pass/fail). Use `gm_flatgrass` |
| `stand` | loads and fires all 39 ordnance of `stand_dupe.txt` |

A suite writes lines to `ACETest.log`; those starting with `FAIL` or `ERR` fail the run.
