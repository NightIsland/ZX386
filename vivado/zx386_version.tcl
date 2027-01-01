# ZX386 core version.
#
# From TBBLUE.FW 1.48 the Next firmware reads an extra core's version from the
# UserID in the .bit header (field a, "zx386;UserID=00010000") and uses it to
# decide whether core3.bit on the SD card is an update for the core in Flash.
# Raise the version for every release you hand out: two different builds with
# the same version can't be ordered, and the firmware won't offer the update.
#
# Format: up to four groups of 1-2 decimal digits, as the firmware shows them,
# e.g. 0.01.00, 1.10.05 or 1.10.05.02. Each group becomes two digits of the
# UserID as written (1.10 is 0110, not 010A); a missing fourth group is 00.
# zx386_build.tcl sources this before write_bitstream. Changing it needs only
# a new bitstream, not a new synthesis or implementation run.
set zx386_version 0.06.00

proc zx386_userid {ver} {
    set g [split $ver .]
    if {[llength $g] < 3 || [llength $g] > 4} { error "ZX386 version \"$ver\": need 3 or 4 groups, e.g. 1.10.05" }
    if {[llength $g] == 3} { lappend g 00 }
    set uid ""
    foreach x $g {
        if {![regexp {^[0-9]{1,2}$} $x]} { error "ZX386 version \"$ver\": \"$x\" is not 1-2 decimal digits" }
        append uid [format %02d [scan $x %d]]
    }
    return $uid
}
