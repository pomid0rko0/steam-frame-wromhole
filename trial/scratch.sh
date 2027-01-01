# the watch as it is, but that as many rays are asked as there are, and all of them told of
sed -i -E 's/^const RAYS := 1 << 17 /const RAYS := 1 << 20 /; s/^const PASS := 1 << 12 /const PASS := 1 << 16 /; s/^const ROOM := 1 << 20 /const ROOM := 1 << 21 /; s/^const TELL := 12 /const TELL := 400 /' godot/pixel_watch.gd
grep -E '^const (EVERY|LATTICE|AROUND|RAYS|PASS|ROOM|TELL)' godot/pixel_watch.gd | cut -c1-40
