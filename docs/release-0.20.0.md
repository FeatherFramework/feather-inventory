# Inventory 0.20.0

Pair with Weapons 0.28.0 and Shops 0.6.0. Add all-or-nothing basket checkout with
one payment and canonical provenance, retaining legacy single-item receipt/API
contracts. The additive nullable shop_orders.basket_json column is created by
the existing startup path; no operator SQL import is needed. Preserve receipts.

Provide direct Equip/Unequip and atomic Lasso replacement, remove inappropriate
weapon/ammo Use actions and improve ammunition/equipment refusal feedback.
Default accepted utility gates on; preserve explicit zero opt-outs. Reject
unverified throwable pickup credit and normalize provisional native increases.
Package current canonical item-image paths with the production UI.

Lua and UI regression checks plus paired checkout scenarios passed. User-confirmed
live acceptance covers basket editing/removal/payment/refusals, utility equipment,
quantity isolation, load/unload, selection, funded restart and shutdown. No new
fault/concurrency certification is claimed. Update reciprocal CI pins after both
source commits are pushed, then require green CI before review/merge.
