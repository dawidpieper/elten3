# Reasons for thread transfer offers

This client change requires a server extension. The contract below is proposed, not an assertion that the current server implements it. Existing offers without a reason retain their current API calls.

## Creating an offer with a reason

`POST /api/v1/forum/threads/offer`

The request contains `threads` (an array of thread IDs), `group` (the destination group ID), and `reason` (plain text). The client trims surrounding whitespace. One reason applies to each thread in a bulk offer.

The server must validate the complete request before creating any offers, using the existing offering permissions and destination restrictions. Creating the offers and storing their reasons must be atomic. A successful response must mean that every requested offer and its reason has been saved. A repeated identical request should not create duplicate offers. Requests with conflicting existing offers must follow the server's existing offer policy rather than silently overwrite them.

This uses a new HTTP operation intentionally: adding a field to the existing PATCH request could let an older server create an offer while ignoring the reason. The client does not retry the new operation without a reason. An unsupported operation or other error leaves the form open with the explanation intact. The server must reject unsupported methods without creating or changing offers.

An empty reason continues to use the existing PATCH operation: the individual thread endpoint for a single offer or `/api/v1/forum/threads/offer` for a bulk offer. Withdrawing an offer also retains its existing call.

## Reading and removing reasons

Forum thread rows should include the optional `offer_reason` string for pending offers. Missing values are treated as empty by the client. Include this field consistently in structure, thread-list and thread responses that use the common thread representation, and invalidate cached data when it changes.

Reasons are intended for moderation, not public post content. The server must expose them only to the offering moderator and moderators authorised to handle the transfer, and enforce these permissions independently of the client. The client displays a nonempty reason as a read-only dialogue from the receiving group's offer menu, before either accepting or refusing the offer.

Accepting, refusing or withdrawing an offer must clear its reason. A later offer must never inherit an earlier explanation. No notification, public post or moderation report is created as a substitute for storing the reason on the offer.

## Client interaction

Choosing a destination opens a form containing the destination button, an optional multiline reason, Offer threads and Cancel. Activating the destination button allows another group to be selected without submitting or clearing the reason. The existing destination categories are preserved. Only submission of the form creates an offer; cancellation does not write anything.

The server contract and end-to-end delivery must be agreed and implemented before releasing the reason feature. Local tests use a simulated server and do not establish production support.