#!/bin/sh
# Which card does the disk ROM use? Runs the system simulation with different
# pairs of cards in the internal (CS1) and external (CS0) slots and checks the
# line the ROM prints. Run ./run.sh once first: this uses its obj_dir/vsys.
#   ./sdcards.sh [cycles]       (JOBS=n: simulations at a time, default 3)
# The model mouse is there because the ROM waits 0.4 s for one if there is none.
cd "$(dirname "$0")"
C=${1:-8000000}
D=$(mktemp -d)
# --floppy makes two disk images, so the count tells the cards apart too
./mksd.py $D/full.img --fw >/dev/null             # everything matches
./mksd.py $D/nofw.img >/dev/null                  # the folder, not bootable
./mksd.py $D/old.img --fw --oldrom >/dev/null     # another version's sddisk.rom
./mksd.py $D/nodir.img --fw --nofolder >/dev/null # bootable, no folder
./mksd.py $D/full2.img --fw --floppy >/dev/null
./mksd.py $D/nofw2.img --floppy >/dev/null
./mksd.py $D/old2.img --fw --oldrom --floppy >/dev/null
head -c 1048576 /dev/zero > $D/blank.img          # not formatted
cat > $D/cases <<EOF
internal-only full none internal card ok, 1 disk images
external-only none full2 external card ok, 2 disk images
internal-no-folder nodir full2 external card ok, 2 disk images
internal-blank blank full2 external card ok, 2 disk images
external-no-folder full nodir internal card ok, 1 disk images
external-same-rom old full2 external card ok, 2 disk images
internal-same-rom nofw old2 internal card ok, 1 disk images
external-bootable nofw full2 external card ok, 2 disk images
both-the-same full full2 internal card ok, 1 disk images
both-old old old2 internal card ok, 1 disk images
internal-not-bootable nofw nofw2 internal card ok, 1 disk images
no-folder-anywhere nodir nodir no /machines/zx386 folder
folder-message blank nodir no /machines/zx386 folder
no-cards none none no SD card
EOF
one() {
    n=$1; i=$2; e=$3; shift 3
    f() { [ $1 = none ] && echo none || echo $D/$1.img; }
    ./obj_dir/vsys +cycles=$C +ps2mouse +optrom=../../roms/sddisk.rom +sdimg=$(f $i) +sdimg0=$(f $e) > $D/$n.log 2>&1
    if grep -aq "ZX386 SD disk: $*" $D/$n.log; then echo "PASS $n"
    else echo "FAIL $n: wanted '$*', got '$(grep -a -m1 'SD disk:' $D/$n.log)'"; fi
}
j=0
while read -r line; do
    one $line &
    j=$((j + 1)); [ $((j % ${JOBS:-3})) = 0 ] && wait
done < $D/cases
wait
echo "logs: $D"
