#!/bin/sh
# The disk menus' K key (switch card): switch, save, restart, and fall back.
# Run ./run.sh once first: this uses its obj_dir/vsys. About 10 minutes; names
# as arguments run only those.
# Prints each run's "SD disk" lines and ZX386.CFG writes, and checks them.
cd "$(dirname "$0")"
D=$(mktemp -d)
A=C=hdd.img/D=/A=/BOOT=C/
./mksd.py $D/int.img --fw --cfg=$A >/dev/null
./mksd.py $D/int_e.img --fw --cfg=${A}CARD=external/ >/dev/null
./mksd.py $D/int_note.img --fw --cfg=CARD=EXTERNAL/${A}X=note/ >/dev/null
./mksd.py $D/int_nocfg.img --fw >/dev/null
./mksd.py $D/ext.img --floppy >/dev/null           # 2 images, own ZX386.CFG
./mksd.py $D/nodir.img --fw --nofolder >/dev/null
./mksd.py $D/noimg.img --noimg >/dev/null
nasm -f bin readloop.asm -o $D/loop.bin
truncate -s 4128768 $D/loop.bin
./mksd.py $D/loop.img --fw --cfg=$A --hdd=$D/loop.bin >/dev/null
I="internal card ok, 1"; E="external card ok, 2"
I1="C=hdd.img|D=|A=|BOOT=C|"        # as mksd.py wrote it
I2="C=HDD.IMG|D=|A=|BOOT=C|"
E2="C=HDD.IMG|D=|A=FD.IMG|BOOT=A|"
# the NMI menu opens once start-up is over: a ROM that waits 1 tick for M
sed 's/add ebx, 27$/add ebx, 1/' ../../sw/sdrom/sdrom.asm > $D/q.asm
nasm -f bin $D/q.asm -o $D/q.bin && python3 ../../sw/sdrom/mkrom.py $D/q.bin $D/q.rom > /dev/null
run() { # name cycles int ext script wanted lines...
    n=$1; c=$2; i=$3; e=$4; k=$5; shift 5
    r=../../roms/sddisk.rom; at=5000000
    case $n in nmi*) r=$D/q.rom; at=10000000;; esac
    ./obj_dir/vsys +ps2mouse +sdtrace +optrom=$r +keyat=$at +cycles=$c +osddump +sdimg=$i +sdimg0=$e +script=$k > $D/$n.log 2>&1
    # (the test disk writes a block of its own: only blocks with C= count)
    grep -a 'BIOS:.*SD disk:\|write block.*C=' $D/$n.log | sed 's/^.*SD disk: //; s/ write block [0-9]*//; s/\([0-9]\) disk images/\1/' > $D/$n.got
    printf '%s\n' "$@" > $D/$n.want
    if cmp -s $D/$n.got $D/$n.want; then echo "PASS $n"
    else echo "FAIL $n"; diff $D/$n.want $D/$n.got; fi
}
if [ -n "$1" ]; then PICK=" $* "; fi
t() { case "${PICK:- $1 }" in *" $1 "*) run "$@" & N=$((N + 1)); [ $((N % 4)) = 0 ] && wait;; esac; }
N=0
# start-up menu: switch, save, start; RESET: the other card is used
t menu 24000000 $D/int.img $D/ext.img MKS_! "$I" "INT: ${I1}CARD=EXTERNAL|" "EXT: $E2" "$E"
# and back again from there; the start-up card's other lines are kept
t back 24000000 $D/int_note.img $D/ext.img MKS_! "$E" "INT: $I2" "$I"
# NMI menu: switch, save, restart
t nmi 24000000 $D/int.img $D/ext.img @KSR "$I" "INT: ${I1}CARD=EXTERNAL|" "EXT: $E2" "$E"
t nmiback 30000000 $D/int_note.img $D/ext.img __@KSR "$E" "INT: $I2" "$I"
# pick drives on the other card there: FD.IMG out of A:, HDD.IMG into D:, boot C:
t nmipick 34000000 $D/int.img $D/ext.img @KDvABSR "$I" "INT: ${I1}CARD=EXTERNAL|" "EXT: C=HDD.IMG|D=HDD.IMG|A=|BOOT=C|" "$E"
# K twice: this card as it was
t nmitwice 24000000 $D/int.img $D/ext.img @KKS "$I" "INT: $I2"
# the other card can't be used: K says so and S keeps this one
t nminodir 24000000 $D/int.img $D/nodir.img @KSR "$I" "INT: $I2" "$I"
t nminoimg 24000000 $D/int.img $D/noimg.img @KSR "$I" "INT: $I2" "$I"
t nminone 24000000 $D/int.img none @KSR "$I" "INT: $I2" "$I"
# a saved card without images
t noimg 6000000 $D/int_e.img $D/noimg.img "" "external card: no disk images" "$I"
# the PC's disk works on after looking at the other card (readloop.asm)
t nmiread 26000000 $D/loop.img $D/ext.img @K/ "$I"
t nmireadbad 26000000 $D/loop.img $D/nodir.img @K/ "$I"
# the saved card is not there; and K with no other card
t gone 6000000 $D/int_e.img none "" "external card: no SD card" "$I"
t onecard 18000000 $D/int.img none MKS "$I" "INT: $I2"
# not saved: only this start; and no ZX386.CFG on the start-up card
t once 24000000 $D/int.img $D/ext.img MK__! "$I" "$I"
t nocfg 18000000 $D/int_nocfg.img $D/ext.img MKS "$I"
# how the NMI menu looks after K
t nmilook 18000000 $D/int.img $D/ext.img @K "$I"
t nmilookbad 18000000 $D/int.img $D/nodir.img @K "$I"
wait
for n in nmiread nmireadbad; do [ -f $D/$n.log ] && echo "$n: $(grep -a 'READLOOP' $D/$n.log | tail -1)"; done
for n in nmilook nmilookbad; do [ -f $D/$n.log ] && sed -n '/OSD text/,/finish/p' $D/$n.log; done
echo "logs: $D"
