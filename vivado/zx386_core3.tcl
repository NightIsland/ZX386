# Make core3.bit for the ZX Spectrum Next (issue 5 / KS3) from Vivado's .bit.
#
# The Next firmware (System/Next 26.11) loads core3.bit on an issue 5 board and
# needs a short .bit header: Vivado 2026.1 writes field a as
# "zx386_top;UserID=...;Version=...;SW_CRC=...;SW_HDR_SHA256=...", which puts
# the sync word (AA995566) at byte ~502, and the firmware does not take that.
# It also files a flashed core under the design name in field a, and from
# TBBLUE.FW 1.48 reads the core's version from the UserID there. So field a is
# rewritten to "zx386;UserID=<8 digits>" (the version from zx386_version.tcl;
# FFFFFFFF, written 0XFFFFFFFF as Vivado does, means no version); the part,
# date and time fields and the configuration data are kept byte for byte.
# (Same fix as the D32Next project's tools/next/package.sh.)
#
# Run by zx386_build.tcl after write_bitstream. On its own, in the Tcl Console:
#   source vivado/zx386_version.tcl
#   source vivado/zx386_core3.tcl
#   zx386_core3 build/system/zx386.bit build/system/core3.bit zx386 [zx386_userid $zx386_version]
# The name is permanent once a core is flashed: don't change it.

proc zx386_core3 {src dst {name zx386} {userid FFFFFFFF}} {
    if {![regexp {^[0-9A-Fa-f]{8}$} $userid]} { error "UserID \"$userid\": need 8 hex digits" }
    set userid [string toupper $userid]
    if {$userid eq "FFFFFFFF"} { set userid 0XFFFFFFFF }
    set fh [open $src rb]; set b [read $fh]; close $fh
    set pre [binary format H* 00090ff00ff00ff00ff0000001]
    if {[string range $b 0 12] ne $pre} { error "$src: not a Xilinx .bit (preamble)" }
    # Fields: one key letter, 2-byte big-endian length, value; 'e' has a
    # 4-byte length and the configuration data.
    set p 13
    set fields [dict create]
    while {[string index $b $p] ne "e"} {
        set k [string index $b $p]
        binary scan [string range $b [expr {$p+1}] [expr {$p+2}]] Su n
        dict set fields $k [string range $b [expr {$p+3}] [expr {$p+2+$n}]]
        set p [expr {$p + 3 + $n}]
        if {$p >= [string length $b]} { error "$src: no data field" }
    }
    binary scan [string range $b [expr {$p+1}] [expr {$p+4}]] Iu len
    set data [string range $b [expr {$p+5}] end]
    if {$len != [string length $data]} { error "$src: data length $len, file has [string length $data]" }
    dict set fields a "$name;UserID=$userid\x00"
    set out $pre
    foreach k [lsort [dict keys $fields]] {
        set v [dict get $fields $k]
        append out $k [binary format S [string length $v]] $v
    }
    append out e [binary format I $len] $data
    set sync [string first [binary format H* aa995566] $out]
    if {$sync < 0 || $sync >= 512} { error "$dst: sync word at byte $sync (must be under 512)" }
    set fh [open $dst wb]; puts -nonewline $fh $out; close $fh
    puts "ZX386: wrote $dst (field a \"$name;UserID=$userid\", sync word at byte $sync)"
}
