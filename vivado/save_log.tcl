# Copy this Vivado session's log into build/vivado.log, where Claude can read it.
#
# In the Tcl Console (after cd Z:/Desktop/Projects/ZX386):
#   source vivado/save_log.tcl
# zx386_build.tcl also does this at the end of every run, failed or not.
#
# Vivado writes vivado.log in the folder it was started from (on Windows that is
# usually %APPDATA%\Xilinx\Vivado); this looks in the likely places and copies the
# newest vivado*.log it finds.

proc zx386_save_log {dest} {
    set dirs {}
    foreach v {APPDATA USERPROFILE HOME} {
        if {[info exists ::env($v)]} {
            lappend dirs $::env($v) \
                [file join $::env($v) Xilinx Vivado] \
                [file join $::env($v) AppData Roaming Xilinx Vivado]
        }
    }
    if {[info exists ::zx386_start_dir]} { lappend dirs $::zx386_start_dir }
    lappend dirs [pwd]

    set best ""
    set best_t 0
    foreach d $dirs {
        foreach f [glob -nocomplain -directory $d vivado*.log] {
            set t [file mtime $f]
            if {$t > $best_t} { set best $f; set best_t $t }
        }
    }
    if {$best eq ""} {
        puts "ZX386: couldn't find vivado.log (looked in: $dirs)"
        return
    }
    file mkdir [file dirname $dest]
    if {[catch {file copy -force $best $dest} err]} {
        puts "ZX386: couldn't copy $best: $err"
    } else {
        puts "ZX386: copied $best to $dest"
    }
}

# Run straight away unless zx386_build.tcl is loading this for later.
if {![info exists ::zx386_building]} {
    zx386_save_log [file join [file normalize [file join [file dirname [info script]] ..]] build vivado.log]
}
