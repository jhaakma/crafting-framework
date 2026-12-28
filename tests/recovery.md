# Carryable container recovery

Use a copy of the affected save. Keep the original and a known good earlier save. Restart Morrowind after installing the updated Lua files. Open the console and switch UI Expansion to Lua mode.

## Inspect the save

```lua
CraftingFramework.CarryableContainer.audit()
```

For two healthy packs with initialized storage, expect `Storage audit - 2 items checked, 2 verified links, 0 issues`. The counts cover the entire save, including disabled storage. A newly created bag may have no storage yet. Zero items checked means there were no saved item records to verify.

The console shows up to five issues. Check MWSE.log for all affected IDs and full orphan inventories. The audit checks forward and reverse links, owner records and world references. Scanning every cell can take a moment. It does not reassign storage or move items.

An **item ID** identifies a specific carried bag. A **storage ID** identifies its hidden container. Keep IDs in quotes. Long numeric IDs lose precision if entered as Lua numbers.

## Check a specific bag

Opening a broken bag attempts a conservative repair once per load. To explicitly retry, replace the example text with the item's unique ID from the report.

```lua
CraftingFramework.CarryableContainer.repair("ITEM_ID")
```

A true result means a unique reference was verified. The command can restore a missing link or remember a reference the normal lookup missed. A false result leaves competing claims unresolved. Reopen the bag and check its contents. A reference found only by scanning may need to be found again after loading.

## Retrieve items from an orphan

Review the inventory, location and owner information of an orphan candidate first. A matching mesh is only a clue. For a unique candidate without an individual owner, use the storage ID.

```lua
CraftingFramework.CarryableContainer.openOrphan("STORAGE_ID")
```

Close the console, inspect the contents and take only the items you recognize. This opens the existing storage without assigning it to another bag. The command rejects duplicate references and storage claimed by an individual copy. It also supports old storage associated only with a shared base item.

Save to a new slot, restart and check the recovered items again. If the original reference and inventory are absent from the save, use the earlier backup. These tools cannot reconstruct missing item records.
