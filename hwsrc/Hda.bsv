package Hda;

import Vector::*;
import ConfigReg::*;
import RegIf::*;
import HdaRegs::*;

typedef struct {
  Bit#(1) reserved;
} HdaCfg;

interface HdaIfc#(numeric type aw, numeric type dw, numeric type fifoDepth, numeric type streams);
  interface RegIf#(aw, dw) regs;
  (* always_ready *) method Bool irq;
endinterface

typedef TLog#(fifoDepth) PtrW#(numeric type fifoDepth);
typedef TAdd#(TLog#(fifoDepth), 1) CntW#(numeric type fifoDepth);

module mkHda#(HdaCfg cfg)(HdaIfc#(aw, dw, fifoDepth, streams))
    provisos (Mul#(TDiv#(dw, 8), 8, dw), Add#(_a, 8, aw),
              Add#(_w0, 1, dw), Add#(_w1, 32, dw));

  HdaRegsIfc#(aw, dw) r <- mkHdaRegs;

  Integer depth   = valueOf(fifoDepth);
  Integer nStream = valueOf(streams);

  Reg#(Bit#(32)) irrR    <- mkConfigReg(0);
  Reg#(Bool)     irvR[2] <- mkCReg(2, False);
  Reg#(Bit#(8))  pwrR    <- mkConfigReg(0);

  Vector#(fifoDepth, Reg#(Bit#(32))) pcmFifo <- replicateM(mkConfigReg(0));
  Reg#(Bit#(PtrW#(fifoDepth))) fHd <- mkConfigReg(0);
  Reg#(Bit#(PtrW#(fifoDepth))) fTl <- mkConfigReg(0);
  Reg#(Bit#(CntW#(fifoDepth))) fCnt <- mkConfigReg(0);

  Reg#(Bit#(32)) lpibR   <- mkConfigReg(0);
  Reg#(Bool)     bcisR[2] <- mkCReg(2, False);

  Reg#(Bool)     icwPend[2] <- mkCReg(2, False);
  Reg#(Bit#(20)) icwVerb[2] <- mkCReg(2, 0);
  Reg#(Bool)     icsClrP[2] <- mkCReg(2, False);
  Reg#(Bool)     fifoWrP[2] <- mkCReg(2, False);
  Reg#(Bit#(32)) fifoWrV[2] <- mkCReg(2, 0);

  Bool sis0 = bcisR[0] && (r.sd_ctl[2] == 1'b1) && (r.intctl[0] == 1'b1);
  Bool gis  = sis0 && (r.intctl[31] == 1'b1);
  Bit#(32) sdStsVal = { 26'b0, pack(fCnt == 0), 2'b0, pack(bcisR[0]), 2'b0 };

  (* no_implicit_conditions, fire_when_enabled *)
  rule drive_regs;
    Bit#(4) nSt = fromInteger(nStream);
    Bit#(8) nFd = fromInteger(depth);
    Bit#(16) st16 = fromInteger(nStream);
    r.arch_id_in(32'h0500_0005);
    r.cap_in({ 8'b0, nFd, st16 });
    r.version_in(32'h0001_0000);
    r.gcap_in({ 16'b0, nSt, nSt, 8'h01 });
    r.ver_hw_in(32'h0000_0100);
    r.statests_in((r.gctl_crst == 1'b1) ? 32'h0000_0001 : 32'h0);
    r.intsts_in({ pack(gis), 30'b0, pack(sis0) });
    r.irr_in(irrR);
    r.ics_in({ 30'b0, pack(irvR[0]), 1'b0 });
    r.sd_sts_in(sdStsVal);
    r.sd_lpib_in(lpibR);
  endrule

  rule step_hda;
    if (r.gctl_crst == 1'b0) begin
      fHd <= 0; fTl <= 0; fCnt <= 0;
      lpibR <= 0;
      bcisR[0] <= False;
      irvR[0] <= False;
    end else begin
      // Verb execution on ICW write
      if (icwPend[0]) begin
        icwPend[0] <= False;
        Bit#(20) verb = icwVerb[0];
        Bit#(12) cid  = verb[19:8];
        Bit#(8)  prm  = verb[7:0];
        if (cid == 12'hF00) begin
          case (prm)
            8'h00: irrR <= 32'h5852_0001; // Vendor/Device ID
            8'h02: irrR <= 32'h0010_0100; // Rev ID
            8'h04: irrR <= 32'h0002_0001; // Subordinate node count
            default: irrR <= 32'h0000_0000;
          endcase
        end else if (cid == 12'hF05) begin
          irrR <= zeroExtend(pwrR);
        end else if (cid == 12'h705) begin
          pwrR <= prm;
          irrR <= zeroExtend(prm);
        end else begin
          irrR <= 32'h0000_0000;
        end
        irvR[0] <= True;
      end else if (icsClrP[0]) begin
        icsClrP[0] <= False;
        irvR[0] <= False;
      end

      // Stream FIFO push + drain when RUN=1
      if (r.sd_ctl[0] == 1'b1) begin
        fHd <= 0; fTl <= 0; fCnt <= 0; lpibR <= 0;
      end else begin
        Bit#(PtrW#(fifoDepth)) nxHd  = fHd;
        Bit#(PtrW#(fifoDepth)) nxTl  = fTl;
        Bit#(CntW#(fifoDepth)) nxCnt = fCnt;
        if (fifoWrP[0]) begin
          fifoWrP[0] <= False;
          if (nxCnt < fromInteger(depth)) begin
            pcmFifo[fTl] <= fifoWrV[0];
            nxTl  = fTl + 1;
            nxCnt = nxCnt + 1;
          end
        end
        if (r.sd_ctl[1] == 1'b1 && nxCnt != 0) begin
          Bit#(32) played = pcmFifo[nxHd];
          nxHd  = nxHd + 1;
          nxCnt = nxCnt - 1;
          lpibR <= lpibR + 4 + (played & 0);
          if (nxCnt == 0) bcisR[0] <= True;
        end
        fHd  <= nxHd;
        fTl  <= nxTl;
        fCnt <= nxCnt;
      end
    end
  endrule

  rule catch_sw;
    if (r.icw_wr) begin icwPend[1] <= True; icwVerb[1] <= r.icw_wr_val[19:0]; end
    if (r.ics_wr && r.ics_wr_val[1] == 1'b1) icsClrP[1] <= True;
    if (r.sd_fifo_wr) begin fifoWrP[1] <= True; fifoWrV[1] <= r.sd_fifo_wr_val; end
    if (r.sd_sts_clr_wr && r.sd_sts_clr_wr_val[2] == 1'b1) bcisR[1] <= False;
  endrule

  interface regs = r.regs;
  method Bool irq = gis;
endmodule

endpackage
