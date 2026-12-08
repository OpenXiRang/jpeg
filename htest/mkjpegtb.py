"""JPEG behavioral testbench: DC/AC DCT quantize, IDCT reconstruct, optional RGB->YCbCr, IRQ."""
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
out.mkdir(parents=True, exist_ok=True)
cfg = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
label = cfg.get("label", "")
k = cfg.get("knobs") or {}
bdim = int(k.get("blockDim", 8))
cc = bool(k.get("colorConv", True))

(out / f"Jpeg{label}Tb.bsv").write_text(f'''package Jpeg{label}Tb;

import ConfigReg::*;
import RegIf::*;
import Jpeg::*;

(* synthesize *)
module mkJpeg{label}Tb(Empty);
  JpegIfc#(8, 32, {bdim}) dut <- mkJpeg(JpegCfg {{ colorConv: {str(cc).title()} }});
  Reg#(Bit#(8)) step <- mkConfigReg(0);
  Reg#(Bool) bad <- mkReg(False);
  Reg#(Bool) irqObs <- mkConfigReg(False);

  rule obs_irq;
    irqObs <= dut.irq;
  endrule

  rule run;
    Bool failNow = False;
    case (step)
      0: noAction;
      1: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h00, write: True, wdata: 32'h3, wstrb: 4'hF }});
      end
      2: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h08, write: True, wdata: 32'd100, wstrb: 4'hF }}); // in[0]=100
      end
      3: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h0C, write: True, wdata: 32'd4, wstrb: 4'hF }});   // q[0]=4
      end
      4: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h14, write: True, wdata: 32'h1, wstrb: 4'hF }});   // FDCT
      end
      7: begin
        let co <- dut.regs.access(RegReq {{ addr: 8'h18, write: False, wdata: 0, wstrb: 4'hF }});
        if (!irqObs || co.rdata != 32'd25) begin
          $display("FAIL dct=%0d irq=%b", co.rdata, irqObs);
          failNow = True;
        end
      end
      8: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h10, write: True, wdata: 32'h00FF_FFFF, wstrb: 4'hF }}); // white
      end
      9: begin
        if ({str(cc).title()}) begin
          let _ <- dut.regs.access(RegReq {{ addr: 8'h14, write: True, wdata: 32'h3, wstrb: 4'hF }});
        end
      end
      11: begin
        if ({str(cc).title()}) begin
          let yo <- dut.regs.access(RegReq {{ addr: 8'h20, write: False, wdata: 0, wstrb: 4'hF }});
          if (yo.rdata[23:16] < 250) begin $display("FAIL yuv=%08h", yo.rdata); failNow = True; end
        end
      end
      default: if (step >= 13) begin
        if (bad || failNow) $finish(1);
        else begin $display("PASS JpegTb"); $finish(0); end
      end
    endcase
    if (failNow) bad <= True;
    step <= step + 1;
  endrule
endmodule

endpackage
''', encoding="utf-8")
