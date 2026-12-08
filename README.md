# hda

Intel High Definition Audio (HDA) controller IP (`RegIf` APB4 slave).

## Features

- `GCAP`, `VMIN/VMAJ`, `GCTL.CRST` controller reset, `STATESTS` codec presence bitmask, `INTCTL`/`INTSTS`.
- Immediate Command (`ICW` / `IRR` / `ICS`) codec verb responder (`Get Parameter` Vendor/Device, Revision, Subordinate Node Count, Power State).
- Parameterized PCM stream FIFO (`fifoDepth`, `streams`) with `SD_CTL.RUN`/`IOCE`, `LPIB` byte position counter, and IOC interrupt generation.
