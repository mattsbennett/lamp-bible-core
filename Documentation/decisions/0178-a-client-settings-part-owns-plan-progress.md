# 0178. A client settings part owns plan progress

The phone follows plans and ticks readings in `user.db`, while the Mac keeps progress in its library. Removing an installed plan can leave a deselection in the phone’s library even when a bundled plan still answers to the same ID. A client settings part alone applies and contributes progress, because joining both ledgers would send that stray deselection to every device.
