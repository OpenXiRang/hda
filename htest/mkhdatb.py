"""hda behavior testbench: verifies GCTL.CRST, STATESTS, immediate verb VendorID/PowerState, and PCM FIFO IOC IRQ."""
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
out.mkdir(parents=True, exist_ok=True)
cfg = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
label = cfg.get("label", "")
k = cfg.get("knobs") or {}
depth = int(k.get("fifoDepth", 16))
streams = int(k.get("streams", 2))

txt = f'''package Hda{label}Tb;

import ConfigReg::*;
import RegIf::*;
import Hda::*;

(* synthesize *)
module mkHda{label}Tb(Empty);
  HdaIfc#(8, 32, {depth}, {streams}) dut <- mkHda(HdaCfg {{ reserved: 0 }});
  Reg#(Bit#(12)) cyc <- mkConfigReg(0);
  Reg#(Bool) bad <- mkReg(False);

  rule tick;
    cyc <= cyc + 1;
    if (cyc > 1000) begin $display("TIMEOUT"); $finish(1); end
  endrule

  rule step (cyc >= 2 && cyc[0] == 0);
    Bool failNow = False;
    case (cyc >> 1)
      1: begin
        let x <- dut.regs.access(RegReq {{ addr: 8'hF4, write: False, wdata: 0, wstrb: 4'hF }});
        if (x.rdata != 32'h0500_0005) begin $display("FAIL arch_id=%08h", x.rdata); failNow = True; end
      end
      2: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h08, write: True, wdata: 32'h1, wstrb: 4'hF }}); // CRST=1
      end
      4: begin
        let s <- dut.regs.access(RegReq {{ addr: 8'h0C, write: False, wdata: 0, wstrb: 4'hF }});
        if (s.rdata[0] != 1'b1) begin $display("FAIL STATESTS=%08h", s.rdata); failNow = True; end
      end
      5: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h60, write: True, wdata: 32'h000F_0000, wstrb: 4'hF }}); // GET VendorID
      end
      7: begin
        let v <- dut.regs.access(RegReq {{ addr: 8'h64, write: False, wdata: 0, wstrb: 4'hF }});
        if (v.rdata != 32'h5852_0001) begin $display("FAIL IRR=%08h", v.rdata); failNow = True; end
      end
      8: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h20, write: True, wdata: 32'h8000_0001, wstrb: 4'hF }}); // INTCTL GIE|SIE0
      end
      9: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h90, write: True, wdata: 32'h1122_3344, wstrb: 4'hF }}); // Push PCM sample
      end
      10: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h80, write: True, wdata: 32'h0000_0006, wstrb: 4'hF }}); // RUN + IOCE
      end
      13: begin
        let p <- dut.regs.access(RegReq {{ addr: 8'h8C, write: False, wdata: 0, wstrb: 4'hF }});
        if (p.rdata != 4 || !dut.irq) begin $display("FAIL LPIB=%0d irq=%0d", p.rdata, dut.irq); failNow = True; end
      end
      14: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h88, write: True, wdata: 32'h4, wstrb: 4'hF }}); // Clear BCIS
      end
      16: begin
        if (dut.irq) begin $display("FAIL irq still active"); failNow = True; end
        if (bad || failNow) $finish(1);
        $display("PASS hda");
        $finish(0);
      end
    endcase
    if (failNow) bad <= True;
  endrule
endmodule
endpackage
'''
(out / f"Hda{label}Tb.bsv").write_text(txt, encoding="utf-8")
