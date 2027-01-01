# Forum visibility preferences and mandatory forums

## Proposed interaction

Offer Hide forum on an ordinary forum row. Keep a Show hidden forums action at group level even when every optional forum is hidden. In that view, Restore forum returns the selected forum to its normal position. Preserve the nearest available selection after either operation.

An authorised group administrator can require a forum to remain visible. Show the reason when hiding is unavailable. Making a forum mandatory must never grant membership or access to it.

## Proposed service changes

The client currently receives group and forum rows through the forum structure. The following additions require server support.

- Provide viewer-specific hidden state and a separate group policy flag on accessible forum rows. Include an explicit capability to change personal visibility and, where authorised, a capability to edit the policy. Keep hidden rows available to the management view.
- Use an authenticated, idempotent preference update for the current member and a distinct administrator-only policy update. Identify the forum by stable ID. Validate membership, access and the latest policy atomically. Return the effective state and structure revision on success. A stale preference request cannot override a newer mandatory policy.
- Mandatory status takes precedence immediately. Clear a conflicting hidden preference when the forum becomes mandatory so that removing the mandate does not unexpectedly hide it again. Invalidate full and incremental structure caches for affected clients and synchronise across devices.
- Hiding changes ordinary list presentation only. Preserve follows, notifications, explicit searches, links, moderation access and actual read positions. Keep hidden-only unread totals distinguishable from visible activity so a visible list never points to an unreachable unread item.

## Failure and compatibility checks

Keep the previous state on cancellation or failure. Refresh the effective state after a concurrent policy change. If support is absent, do not offer local-only hiding. Existing clients can keep displaying all accessible forums.

Test two devices, account changes, an empty visible list, restored forums, an expired membership, a forum moved between groups and a policy update racing a hide request. Ensure that caches and aggregate counts do not disclose inaccessible groups.
