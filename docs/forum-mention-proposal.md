# Optional mentions from forum post text

## Proposed behaviour

Keep manual mentions available. Leave automatic mentions off until the author enables them. For a new post containing eligible @names, offer a keyboard-accessible recipient list before submission. The author can remove individual names, publish without mentions or return to editing. Cancelling publication sends nothing.

Typing or completing a name only inserts text. It never schedules a delivery on its own. Exclude email addresses, quoted posts, examples in code and the author's own name. Resolve candidates by the service's account name rules, preserving the spelling in the post. Do not infer consent from presence, participation or whether someone follows a thread.

## Proposed service contract

The current manual mentions operation accepts existing thread and post identifiers. It cannot alone guarantee that a retry of a post submission will not notify people twice.

- Advertise support for automatic mentions explicitly. Provide separate account choices for offering automatic mentions while composing and receiving automatic mention notifications. Preserve existing manual mention preferences.
- Accept the selected account identifiers with the existing new-thread or reply submission, including the same submission identity used for retries. Revalidate each selection against the final text, current access, blocking, recipient preferences and normal mention limits on the server.
- Bind delivery to the post actually committed, including an appended reply. Commit the post and the delivery intentions together. Deduplicate by submission and recipient, including repeated tokens and overlapping manual requests for that submission. An uncertain response followed by retry must not publish the post or deliver notifications twice.
- Distinguish automatic and manual events for recipient filtering. Do not expose blocking or private preferences to the author. A failed delivery after publication must not prompt the author to repost. Editing an existing post must not silently notify its previous recipients again.

## Acceptance checks

Check opt-out at both ends, mixed-case repeats, punctuation, quoted names followed by an original reply, explicit exclusions, a changed draft, invalid names, a removed participant and overlapping manual mentions. Test cancellation, timeout after commit and replay from another device. Clients without the capability continue publishing and sending manual mentions as before.
