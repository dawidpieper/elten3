# Sent forum mentions

## Proposed interaction

Keep Received mentions and its Quick Action unchanged. Offer Sent mentions beside it when the service advertises support. List the newest deliveries first, one row per recipient, with recipient, thread title and send time. Opening a row shows the original message with an action to visit the referenced post. Preserve selection by delivery identifier when returning. Provide Load more and separate empty, unavailable and retry states.

## Service changes required

The existing forum mentions list supplies an author and supports the received and unseen views. A sent view needs the recipient instead. A dedicated authenticated read operation, provisionally GET /api/v1/forum/mentions/sent, avoids an older server silently returning the inbox for an unknown query option.

- Derive the sender from the session. Do not accept an arbitrary sender. Return only deliveries the requesting account actually sent, including deliveries created on another device.
- Page by an opaque cursor over send time and a stable delivery identifier. Return a next cursor only when another page exists. For a multi-recipient submission return one successful delivery per recipient. Preserve repeated, intentional mentions of the same post.
- Each entry needs an identifier, recipient display name, message as sent and send time. Include thread title, thread ID and post ID only while the sender can still open that destination. Apply the same rules to deleted content and withdrawn access. Use an unavailable target state instead of exposing restricted titles or previews.
- Recheck access on opening a post. Listing sent deliveries must never acknowledge received mentions, reveal whether a recipient read a mention or change unread counts. Opening the destination follows normal forum read behaviour.

## Compatibility and acceptance

Advertise support only when the authenticated sent list is available. If old deliveries were not retained, report the earliest available history explicitly. Do not reconstruct records from a device log.

Check a new account, multiple recipients, repeated mentions, two accounts on one device, loss of access between listing and opening, a deleted post, pagination while new mentions arrive and a failed page followed by retry. Confirm that the received list and its unread count remain unchanged throughout browsing.
