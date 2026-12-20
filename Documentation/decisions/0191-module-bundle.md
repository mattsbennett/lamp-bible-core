# 0191. A module bundle stores whole modules in share order

AirDrop delivers separate modules as separate files to open, so a
`.lampbundle` carries them together in one zip. Each `.lamp` is already
packed, and storing it unchanged keeps the space needed to unpack the
bundle within the size of the file. Lamp identifies each module by its
contents, so a manifest would give a second account that could disagree.
