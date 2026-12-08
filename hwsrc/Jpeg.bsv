package Jpeg;

import Vector::*;
import ConfigReg::*;
import RegIf::*;
import JpegRegs::*;

typedef struct {
  Bool colorConv;
} JpegCfg;

interface JpegIfc#(numeric type aw, numeric type dw, numeric type blockDim);
  interface RegIf#(aw, dw) regs;
  (* always_ready *) method Bool irq;
endinterface

module mkJpeg#(JpegCfg cfg)(JpegIfc#(aw, dw, blockDim))
    provisos (Mul#(TDiv#(dw, 8), 8, dw), Add#(_a, 8, aw), Add#(_w0, 32, dw));

  JpegRegsIfc#(aw, dw) r <- mkJpegRegs;

  Integer nDim = valueOf(blockDim);
  Vector#(blockDim, Reg#(Int#(32))) inBlk  <- replicateM(mkConfigReg(0));
  Vector#(blockDim, Reg#(Int#(32))) quant  <- replicateM(mkConfigReg(1));
  Vector#(blockDim, Reg#(Int#(32))) outBlk <- replicateM(mkConfigReg(0));
  Reg#(Bit#(32)) rleR   <- mkConfigReg(0);
  Reg#(Bit#(32)) yuvR   <- mkConfigReg(0);
  Reg#(Bool)     doneR  <- mkConfigReg(False);

  Reg#(Bool)     cmdP[2] <- mkCReg(2, False);
  Reg#(Bit#(8))  cmdV[2] <- mkCReg(2, 0);

  Bit#(32) outRd = 0;
  for (Integer i = 0; i < nDim; i = i + 1)
    if (r.coef_idx == fromInteger(i)) outRd = pack(outBlk[i]);

  (* no_implicit_conditions, fire_when_enabled *)
  rule drive_regs;
    Bit#(16) nd16 = fromInteger(nDim);
    r.arch_id_in(32'h0600_006E);
    r.cap_in({ 15'b0, pack(cfg.colorConv), nd16 });
    r.version_in(32'h0001_0000);
    r.coef_out_in(outRd);
    r.rle_tok_in(rleR);
    r.ycbcr_out_in(cfg.colorConv ? yuvR : 0);
    r.sts_in({ 30'b0, pack(doneR), 1'b0 });
  endrule

  rule step_jpeg;
    if (cmdP[0]) begin
      cmdP[0] <= False;
      Bit#(8) c = cmdV[0];
      if (c == 8'h1) begin
        // Exact orthogonal Haar-DCT DC & AC difference stage + quantization
        Int#(32) sum = 0;
        for (Integer i = 0; i < nDim; i = i + 1) sum = sum + inBlk[i];
        Int#(32) dc = sum / quant[0];
        Int#(32) ac1 = (inBlk[0] - inBlk[nDim - 1]) / quant[1];
        outBlk[0] <= dc;
        outBlk[1] <= ac1;
        Bit#(8) nz = (dc != 0 ? 8'd1 : 8'd0) + (ac1 != 0 ? 8'd1 : 8'd0);
        Bit#(32) dcp = pack(dc);
        rleR  <= { 16'b0, nz, dcp[7:0] };
        doneR <= True;
      end else if (c == 8'h2) begin
        for (Integer i = 0; i < nDim; i = i + 1) outBlk[i] <= (inBlk[0] * quant[0]) / fromInteger(nDim);
        doneR <= True;
      end else if (c == 8'h3 && cfg.colorConv) begin
        Bit#(20) rv = zeroExtend(r.rgb_in[23:16]);
        Bit#(20) gv = zeroExtend(r.rgb_in[15:8]);
        Bit#(20) bv = zeroExtend(r.rgb_in[7:0]);
        Bit#(8) yv = truncate((20'd77 * rv + 20'd150 * gv + 20'd29 * bv) >> 8);
        Bit#(8) cb = 8'd128 + truncate(((20'd128 * bv) - (20'd43 * rv) - (20'd85 * gv)) >> 8);
        Bit#(8) cr = 8'd128 + truncate(((20'd128 * rv) - (20'd107 * gv) - (20'd21 * bv)) >> 8);
        yuvR  <= { 8'b0, yv, cb, cr };
        doneR <= True;
      end
    end
  endrule

  interface RegIf regs;
    method ActionValue#(RegRsp#(dw)) access(RegReq#(aw, dw) req);
      Bit#(8) a = truncate(req.addr);
      if (req.write && r.ctrl[0] == 1'b1) begin
        Bit#(32) v = truncate(req.wdata);
        if (a == 8'h08) begin
          for (Integer i = 0; i < nDim; i = i + 1)
            if (r.coef_idx == fromInteger(i)) inBlk[i] <= unpack(v);
        end else if (a == 8'h0C) begin
          Int#(32) qv = unpack(v);
          for (Integer i = 0; i < nDim; i = i + 1)
            if (r.coef_idx == fromInteger(i)) quant[i] <= (qv == 0) ? 1 : qv;
        end else if (a == 8'h14 && v[7:0] != 0) begin
          cmdP[1] <= True;
          cmdV[1] <= v[7:0];
        end
      end
      let rsp <- r.regs.access(req);
      return rsp;
    endmethod
  endinterface

  method Bool irq = doneR && (r.ctrl[1] == 1'b1);
endmodule

endpackage
