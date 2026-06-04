# Jellyfin 10.11.x Folder Query Performance Patch

A one-line backport of the folder-query inversion from Jellyfin 12.0's
[PR #16062 "Query Performance Improvements"](https://github.com/jellyfin/jellyfin/pull/16062)
to **Jellyfin 10.11.x**, for servers that can't wait for 12.0.

## The problem

On large libraries, browsing any **folder-based** library view (books,
audiobooks, music folders, mixed-content "Shows by folder" views…) spins
forever — the infamous *blue ring*. Upstream issue:
[#15141](https://github.com/jellyfin/jellyfin/issues/15141).

Root cause: when Jellyfin fills per-folder user data (unplayed counts), the
recursive item query translates `AncestorIds` filtering into a **correlated
`EXISTS`** subquery. SQLite then drives the plan from `IsFolder = 0` — i.e.
it scans **every media item in the database** and probes `AncestorIds` +
`UserData` once per row, *per folder shown on the page*.

The cost is proportional to your **total library size**, not the folder's
size. Measured on a 640K-item database:

| | per folder | 24-folder page |
|---|---|---|
| Stock 10.11.10 | ~1.8–2.2 s | **45–60 s** |
| Patched | ~0.04 s | **< 1 s** |

Live API measurements (same server, same request,
`/Items?ParentId=…&EnableUserData=true&Limit=24`):

| | cold | warm |
|---|---|---|
| Stock | 48.7 s | 9.1 s |
| Patched | 0.56 s | **0.024 s** |

## The fix

12.0 restructured the whole data layer (`DescendantQueryHelper`,
`ItemCountService`, 9 schema migrations — not backportable). But the part
that fixes this bug distills to inverting one predicate in
`Jellyfin.Server.Implementations/Item/BaseItemRepository.cs`:

```csharp
// before: correlated EXISTS — probe AncestorIds per BaseItems row
baseQuery = baseQuery.Where(e => e.Parents!.Any(f => filter.AncestorIds.Contains(f.ParentItemId)));

// after: uncorrelated IN — enumerate the folder's descendants first
var ancestorIds = filter.AncestorIds;
baseQuery = baseQuery.Where(e => context.AncestorIds
    .Where(f => ancestorIds.Contains(f.ParentItemId))
    .Select(f => f.ItemId)
    .Contains(e.Id));
```

Same rows returned (verified count-identical on real data); SQLite now
drives the plan from the pre-existing `IX_AncestorIds_ParentItemId` index,
so cost scales with folder size instead of database size. No schema
changes, no migrations, no plugin ABI impact (plugins compile against
`MediaBrowser.Controller`, not this assembly).

## Requirements

- Jellyfin **10.11.x** installed from the official packages
  (patch authored against the `v10.11.10` tag; check it applies cleanly on
  other 10.11.x point releases before using)
- .NET 9 SDK on any build machine (doesn't have to be the server)
- `git`

## Apply

```sh
./apply-and-build.sh            # defaults to v10.11.10
# or: ./apply-and-build.sh v10.11.11
```

This clones the matching Jellyfin tag, applies the patch, builds, and
prints the path of the resulting `Jellyfin.Server.Implementations.dll`.

## Deploy

```sh
# 1. BACK UP the stock DLL first
cp -a /usr/lib/jellyfin/bin/Jellyfin.Server.Implementations.dll \
      /root/Jellyfin.Server.Implementations.dll.stock

# 2. Overlay the patched DLL
cp jellyfin-src/Jellyfin.Server.Implementations/bin/Release/net9.0/Jellyfin.Server.Implementations.dll \
   /usr/lib/jellyfin/bin/Jellyfin.Server.Implementations.dll

# 3. Restart
systemctl restart jellyfin
```

## Rollback

```sh
cp -a /root/Jellyfin.Server.Implementations.dll.stock \
      /usr/lib/jellyfin/bin/Jellyfin.Server.Implementations.dll
systemctl restart jellyfin
```

Or simply `apt reinstall jellyfin-server`.

## Caveats

- **Every Jellyfin package upgrade silently reverts the patch** — the
  package overwrites the DLL. Re-run apply/deploy after upgrading (against
  the new tag).
- The patched DLL must be built from the **exact tag matching your
  installed server version**.
- This becomes obsolete on Jellyfin **12.0**, which contains the real fix.
  Delete the overlay and move on when you upgrade.

## Credits

- The fix is distilled from upstream
  [jellyfin/jellyfin#16062](https://github.com/jellyfin/jellyfin/pull/16062)
  by the Jellyfin team — all credit for the insight belongs there.
- Bug report: [jellyfin/jellyfin#15141](https://github.com/jellyfin/jellyfin/issues/15141).

## License

GPL-2.0, same as Jellyfin (the patch is a derivative of Jellyfin source).
