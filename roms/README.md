# ROM images

Loaded into SRAM before the CPU starts (in simulation, preloaded into the SRAM model).

| File | Loaded at | What it is | Licence |
|---|---|---|---|
| `bios.rom` | F0000 (64 KB) | Bochs BIOS as built for z486_MiSTer (`verilator/boot0.rom` in github.com/nand2mario/z486_MiSTer) | LGPL (Bochs project) |
| `sddisk.rom` | C8000 (10 KB) | ZX386 SD card disk option ROM (v2: A:, C:, D:, menu), built from `sw/sdrom/sdrom.asm` (`nasm -f bin sdrom.asm -o sdrom.bin && python3 mkrom.py sdrom.bin sddisk.rom`) | ours |
| `vgabios.rom` | C0000 (32 KB) | Plex86/Bochs LGPL VGA BIOS (`sd/vgabios/vgabios-lgpl` in github.com/alfikpl/ao486) | LGPL |

z486_MiSTer's own VGA BIOS (`boot1.rom`) is Tseng Labs' ET4000 BIOS, which is
copyrighted, so it is not used here.
