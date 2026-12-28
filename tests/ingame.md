# Crafting Framework in-game regressions

This suite drives a dedicated Morrowind process through mwseMCP. It runs outside the packaged mod. It adds items and world objects, changes skills, opens menus, deliberately breaks a disposable pack link, saves and reloads. Never run it during normal play.

## Required before publishing Crafting Framework

Run the full suite on the installed candidate before pushing a version. Compare the installed package files with the candidate, including additions and removals. Record the revision or file hashes, runner hash, relevant mod versions and MWSE build. Prefer preparing the version locally with `--no-push` first. Keep the runner, checker, saves, logs and dumps outside the shipped mod.

Use a fresh process and log. After the run, exit normally, preserve the complete log, check for a new crash dump and run the adjacent checker with Python 3 from the tests directory.

```powershell
python .\check_ingame.py 'C:\games\Morrowind installs\Vanilla+\Morrowind\MWSE.log'
```

The checker compares the ordered start and pass messages with every step in `ingame.lua`, checks the completion record and looks for crashes and framework tracebacks through shutdown. It groups additional diagnostics by message and first line. Review those diagnostics for interference even on exit code zero. Confirm the bridge status from the same run, including all five expected loads. The checker alone cannot establish which files were installed, whether the process exited normally or whether the log is fresh.

Record the result and any remaining manual checks against the tested candidate. Keep publication pending if the run is incomplete, fails, crashes, or has unresolved errors affecting the candidate. Repeat after changes to tested behavior, relevant dependencies or the suite. Reuse a passing run for the same unchanged candidate. The author still confirms manual acceptance before publication.

## Test setup

Use Vanilla+ with MWSE, Crafting Framework, Ashfall, Sophisticated Save System and the mwseMCP bridge. Start with a copy of a stable outdoor save at a clear location near a non-hostile NPC. The stock test expects room ahead for a crate, an unmodified C placement binding, timed crafting enabled, and both Ashfall tanning recipes known. The player should have no Star, petty gem, Ring of Aversion, large common bottle or uninitialized Survivalist's Pack in inventory. Existing initialized packs are fine if the storage audit is clean.

Copy the input save to a new filename matching `CFtest_<lettersOrDigits>.ess`. Reserve an unused output stem matching `CFprobe_<lettersOrDigits>`. Keep the original save outside both slots. The harness requires a fresh process at the main menu, with no player loaded. It disables save rotation in memory, blocks saves outside the output slot and restores the save manager settings at completion. The output slot is reused for several checkpoints in that run.

For example, from the live Data Files folder, set `$source` to the full path of a suitable save and run the following in PowerShell. Keep the paths and hash for cleanup.

```powershell
$id = [guid]::NewGuid().ToString('N')
$base = "CFtest_$id.ess"
$slot = "CFprobe_$id"
$saves = (Resolve-Path -LiteralPath '../Saves').Path
$copy = Join-Path $saves $base
$outputSave = Join-Path $saves "$slot.ess"
if (Test-Path -LiteralPath $outputSave) { throw 'Occupied output slot' }
$originalHash = (Get-FileHash -LiteralPath $source).Hash
[IO.File]::Copy($source, $copy, $false)
if ((Get-FileHash -LiteralPath $copy).Hash -ne $originalHash) { throw 'Save copy mismatch' }
Write-Output "Input $base and output $slot"
```

## Run from mwseMCP

1. Read the bridge usage guide, launch the game and check that `mw_get_state` shows the main menu. Keep the game in the foreground if background execution is disabled.
2. Read the reviewed `ingame.lua` file as text. Send its contents through `mw_eval_lua` inside this wrapper, substituting the actual test filenames. The wrapper returns the number of scheduled steps.

   ```lua
   local function build()
       -- Insert the entire ingame.lua file here, including its final return.
   end
   return build()("CFtest_example.ess", "CFprobe_example")
   ```

3. Let the game run without input through each load. Check `[CF test]` lines in `MWSE.log` or read this status through `mw_eval_lua`.

   ```lua
   local t = Agent.cfTest
   return {running=t.running, passed=#t.runs, total=t.total, step=t.step,
           waiting=t.waiting, loads=t.loads, error=t.error}
   ```

4. Require a completed run, equal passed and total counts, no error, and no corresponding Crafting Framework callback errors in the log. The missing-tool test deliberately logs “For recipe cftest_explicit, required tool has not been registered”. A bridge timeout during a load can leave the test running. Check status before retrying. If the game exits unexpectedly, preserve the log and minidump before launching again.
5. To stop early, evaluate `Agent.cfTest.stop("Stopped")`. Close the test process after each run. Test-only registrations and the save guard intentionally remain until exit. Recheck the source hash and archive only the recorded input copy and output save outside Saves so they cannot become the latest quickload target. Preserve evidence before starting another process.

## Coverage

Step labels use the audit numbers. The runner uses live inventory records, native tooltip construction, real menu callbacks, timers, collision geometry, events, save serialization and reloads. For repeatability it invokes some handlers directly and dispatches selected events programmatically. It does not drive physical mouse movement or judge rendered pixels. A checkpoint after the copied pack test can also be loaded in a different process to compare the saved item and storage IDs, contents and tooltip.

## Focused manual checks

For changes to recharge or carryable inventory interactions, verify the physical input path on a disposable save outside the runner. Use a character without an existing Star or Ring of Aversion. Run these lines once in UI Expansion's Lua console, then close it.

```lua
tes3.addItem{reference=tes3.player,item="Misc_SoulGem_Azura",count=1,soul="rat"}
tes3.addItem{reference=tes3.player,item="ring of aversion",count=1}
tes3.addItemData{to=tes3.player,item="ring of aversion"}.charge=0
tes3.addItem{reference=tes3.player,item="ashfall_pack_04",count=2}
```

1. Drag the filled Star onto the depleted ring and confirm. Hover over the empty Star immediately, then reopen inventory and hover again. Either roll is fine. Expect one empty Star, a normal tooltip and no crash.
2. Equip one pack and use the configured quick modifier (normally Shift) to open it. Put the ring inside. Open the other pack and put the empty Star in it. Drop and pick up one pack, save in a new disposable slot, then quit normally. Restart and open both through inventory. Expect one distinct item in each and working equip and open controls. Leave the original save untouched.
