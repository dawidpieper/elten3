# Feed conversation subscriptions

This is a proposed server extension. The client can already mute a conversation locally. Receiving replies from a conversation outside the user's normal feed requires server delivery.

## Behaviour

Control+L acts on the entire conversation from a post or any reply. The root post ID identifies the conversation. Following the author and following a conversation are independent.

| Current state | Control+L | Successful post or reply |
| --- | --- | --- |
| `none` | `following` | `following` |
| `following` | `unfollowed` | `following` |
| `unfollowed` | `following` | `unfollowed` |

Store the state per account and root post. Reading, liking and viewing a profile leave it unchanged. Apply automatic following in the same transaction as publishing a text or audio post, including posts made by other clients. A failed submission changes nothing. Preserve an explicit opt-out across later replies, restarts and devices until the user explicitly follows again. When enabling the feature, use existing participation to initialise subscriptions where appropriate.

## Reading state

Include one entry per accessible conversation in the existing `data` object returned by `GET /api/v1/feeds`, `GET /api/v1/feeds/{id}/responses` and `GET /api/v1/feeds/followed`. Return the affected entry on successful publication through `POST /api/v1/feeds`, including binary uploads.

```json
{
  "conversation_subscriptions": [
    { "id": 42, "state": "none", "revision": 0 }
  ]
}
```

Use positive integer root IDs and monotonically increasing, non-negative integer revisions per account and root. Advance the revision on each state change. Include changed subscriptions in incremental feed updates even without new posts. This allows other devices to refresh and prevents a delayed response from undoing a newer choice. Only advertise entries when the write and delivery paths are available.

## Changing state

`PUT /api/v1/feeds/{root_id}/subscription` accepts a desired `state` of `following` or `unfollowed`. Authenticate the caller, check access to the root and return the resulting entry in `data.conversation_subscriptions`. Repeating a request for the current state is safe. Reject invalid states and inaccessible, deleted or non-root targets. Never disclose another user's subscriptions.

Deliver subsequent accessible replies through the existing followed-feed stream, including replies by authors the subscriber does not follow. Deduplicate entries by post ID. Keep ordinary discovery and mention rules for `none`. For `unfollowed`, suppress conversation alerts, including direct mentions. Keep the conversation available for manual reading. Recheck access on delivery, respect blocks and remove subscriptions when the conversation is deleted.

## Compatibility

Older servers omit the new data. Control+L then retains the existing device-local mute with explicit wording. A missing status never implies an active subscription. Existing local mutes continue to suppress sounds until explicitly cleared. A confirmed manual follow clears the corresponding local mute. The client never subscribes the user to the author's entire feed or polls individual conversations to emulate delivery.
