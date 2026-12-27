"""Runs the in-game test suites on a local dedicated server, through RCON.

    py tests/run.py                  every suite
    py tests/run.py unit flight      only those
    py tests/run.py --reload         change level first, needed after editing content files

ACE_TEST_SERVER is the server folder (default C:/gmod) and ACE_TEST_EXEC the RCON
script (default ../haulers/tools/exec_gmod.py). Human players must not be in the way.
"""
import os
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
SERVER = os.environ.get("ACE_TEST_SERVER", "C:/gmod")
EXEC = os.environ.get("ACE_TEST_EXEC", os.path.join(HERE, "..", "..", "haulers", "tools", "exec_gmod.py"))
DATA = os.path.join(SERVER, "garrysmod", "data")
DEPLOY = os.path.join(DATA, "ace_tests")
NOTICE = os.path.join(DATA, "agentes", "ace_tests.txt")

# name -> seconds it may take
SUITES = {"unit": 30, "countermeasures": 45, "cookoff": 90, "flight": 300, "stand": 300}


def rcon(command):
    out = subprocess.run([sys.executable, EXEC, command], capture_output=True, text=True, errors="replace", timeout=120).stdout
    return "\n".join(out.splitlines()[1:])


def lua(code):
    return rcon("lua_run " + code)


def run(name):
    lua("RunString(file.Read('ace_tests/lib.txt','DATA'))")
    lua("RunString(file.Read('ace_tests/%s.txt','DATA'),'RunString_%s')" % (name, name))
    deadline = time.time() + SUITES[name]
    while time.time() < deadline:
        time.sleep(3)
        if "@@true" in lua("print('@@'..tostring(ACETest.done))"):
            break
    else:
        print("FAIL %s did not finish in %d s" % (name, SUITES[name]))
    out = lua("for _,l in ipairs(ACETest.log) do print('@@'..l) end")
    return [line[2:] for line in out.splitlines() if line.startswith("@@")]


def main():
    args = sys.argv[1:]
    reload_map = "--reload" in args
    names = [a for a in args if not a.startswith("--")] or list(SUITES)
    unknown = [n for n in names if n not in SUITES]
    if unknown:
        sys.exit("Unknown suite: %s. Available: %s" % (", ".join(unknown), ", ".join(SUITES)))

    os.makedirs(DEPLOY, exist_ok=True)
    os.makedirs(os.path.dirname(NOTICE), exist_ok=True)
    for file in os.listdir(HERE):
        if file.endswith(".lua"):
            shutil.copy(os.path.join(HERE, file), os.path.join(DEPLOY, file[:-4] + ".txt"))
    shutil.copy(os.path.join(HERE, "stand_dupe.txt"), DEPLOY)
    with open(NOTICE, "w", encoding="utf-8") as notice:
        notice.write("ACE test run in progress\n")

    failed = 0
    try:
        if reload_map:
            level = lua("print('@@'..game.GetMap())").split("@@")[-1].strip()
            rcon("say ACE tests: reloading the map in 5 seconds")
            time.sleep(5)
            rcon("changelevel " + level)
            time.sleep(60)
        for name in names:
            print("== " + name)
            lines = run(name)
            for line in lines:
                print(line)
            failed += sum(line.startswith(("FAIL", "ERR")) for line in lines)
    finally:
        lua("hook.Remove('OnLuaError','ace_test') ACETest=nil")
        shutil.rmtree(DEPLOY, ignore_errors=True)
        os.remove(NOTICE)

    print("== %d failure(s)" % failed)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
