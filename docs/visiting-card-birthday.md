# Proposed visiting card birthday and age contract

The desktop client already uses the account configuration and user card endpoints. This proposal adds optional fields to those responses. No new endpoint is required.

## Account privacy

Return both `card_show_birthday` and `card_show_age` as 0 or 1 in the authenticated account configuration only when both settings are enforced. Accept them in the existing configuration update. Omitted values leave the previous choices unchanged. Reject invalid values. Day and month sharing defaults to off. For existing accounts, preserve the current age policy on migration without broadening access.

## Viewer-specific card

Apply the profile visibility and contact rules first. Do not send a birth year or an unfiltered birth date in the card, including nested profile data. The owner can still edit the date through their private account settings. The two switches are independent.

Return `age` on every upgraded card, using a non-negative integer for a permitted, known age and null otherwise. The presence of this key distinguishes an upgraded card from a legacy card that calculates age from a complete profile date.

Only when permitted, return `birthday` as an object with integer `month` and `day`. Omit it for missing or invalid dates. Support 29 February. Never derive age from a visible birthday. For a hidden profile return neither birthday data nor a usable age.

## Rollout checks

Test all four visibility combinations with the owner, a contact and a stranger, including changes to profile visibility. Check an incomplete date, leap day, birthdays around midnight and a previously cached card after consent is withdrawn. Verify that older clients cannot recover hidden values from other profile fields. Do not enable the switches until server-side filtering is deployed.
