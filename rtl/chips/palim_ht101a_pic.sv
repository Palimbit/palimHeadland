// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit)
// The two 8259A functions of the Headland HT101A (G2 GC101) as the PC AT
// pair: two palim_pic8259_core of palimPCPeripherals with CASCADE=1, the
// master at 20h/21h with SP=1, the slave at A0h/A1h with SP=0, CAS0-2 from
// the master to the slave and the slave's INT on master IR2. Around the
// pair this module has the chip select of each port, the bus handshake of the
// device fabric and of the 286 interrupt acknowledge, and the data bus during
// INTA. No timescale.
module palim_ht101a_pic #(
 // Strict profile only: an ICW1 with IC4=0 is not refused on the bus. The
 // chip rejects it and stays uninitialised.
 parameter integer OPTIONAL_ICW4=0,
 // Production profile: programming the chip refuses (an OCW before ICW1,
 // IC4=0, SFNM in a slave) is not reported as a bus error.
 parameter integer GUEST_SAFE=0,
 // 1: palim_at_pic_compact in place of the two cores. INT follows an input, and
 // done an access, some clocks later (see there); error is always 0.
 parameter integer COMPACT=0
)(
 input wire clk,reset,
 // Device fabric: one byte access to 20h/21h (master) or A0h/A1h (slave) per
 // access pulse, answered by done. idle: a new access can be taken.
 input wire access,writing,input wire [15:0] port,input wire [7:0] wdata,
 output wire idle,output reg done,output reg [7:0] rdata,output reg [1:0] error,
 // IRQ0-15 as the board wires them, synchronous to clk. IRQ2 is the
 // cascade input: the slave's INT, ORed with irq[2] (not driven by the board).
 input wire [15:0] irq,
 // The 286 acknowledge: inta_strobe is a cycle of the CPU's INTA bus cycle,
 // inta_phase 0 for the first pulse, 1 for the second. The CPU takes a pulse
 // when inta_ready is high in a strobe cycle, and the vector with the second.
 output wire intr,input wire inta_strobe,inta_phase,output wire inta_ready,output wire [7:0] vector
);
 generate if(COMPACT!=0)begin:compact
  wire finished;wire [7:0] data;
  palim_at_pic_compact pair(.clk(clk),.reset(reset),.access(access),.writing(writing),.slave(port[7]),.address(port[0]),
   .wdata(wdata),.idle(idle),.done(finished),.rdata(data),.irq(irq),.intr(intr),.inta_strobe(inta_strobe),
   .inta_phase(inta_phase),.inta_ready(inta_ready),.vector(vector));
  always @*begin done=finished;rdata=data;error=2'd0;end
  /* verilator lint_off UNUSEDSIGNAL */
  wire unused=&{1'b0,port[15:8],port[6:1]};
  /* verilator lint_on UNUSEDSIGNAL */
 end else begin:direct
 wire slave_int;
 wire [7:0] master_ir={irq[7:3],irq[2]|slave_int,irq[1:0]};
 // The chips' transaction interface: an I/O access goes to one chip, an INTA
 // pulse to both (the INTA pin is shared).
 reg m_valid,s_valid,c_write,c_address,c_inta,c_end;reg [7:0] c_wdata;
 wire m_ready,s_ready,m_rsp_valid,s_rsp_valid,m_error,s_error,m_rsp_inta,s_rsp_inta,m_drive,s_drive;
 wire [7:0] m_rdata,s_rdata;
 wire [2:0] cas,s_cas_out;wire m_cas_drive,s_cas_drive;
 /* verilator lint_off UNUSEDSIGNAL */
 wire [7:0] m_irr,m_isr,m_imr,s_irr,s_isr,s_imr;wire m_init,s_init;wire [1:0] m_phase,s_phase;
 wire [31:0] m_ops,m_acks,s_ops,s_acks;
 /* verilator lint_on UNUSEDSIGNAL */
 palim_pic8259_core #(.CASCADE(1)) pic_master(.clk(clk),.bus_reset(reset),.system_reset(reset),.irq(master_ir),
  .valid(m_valid),.ready(m_ready),.write(c_write),.address(c_address),.inta(c_inta),.wdata(c_wdata),
  .rsp_valid(m_rsp_valid),.rsp_ready(1'b1),.rdata(m_rdata),.error(m_error),.rsp_inta(m_rsp_inta),
  .inta_end(c_end),.interrupt_request(intr),
  .irr(m_irr),.isr(m_isr),.imr(m_imr),.initialized(m_init),.ack_phase(m_phase),.operations(m_ops),.acknowledges(m_acks),
  .sp(1'b1),.cas_in(3'd0),.cas_out(cas),.cas_drive(m_cas_drive),.rsp_drive(m_drive));
 palim_pic8259_core #(.CASCADE(1)) pic_slave(.clk(clk),.bus_reset(reset),.system_reset(reset),.irq(irq[15:8]),
  .valid(s_valid),.ready(s_ready),.write(c_write),.address(c_address),.inta(c_inta),.wdata(c_wdata),
  .rsp_valid(s_rsp_valid),.rsp_ready(1'b1),.rdata(s_rdata),.error(s_error),.rsp_inta(s_rsp_inta),
  .inta_end(c_end),.interrupt_request(slave_int),
  .irr(s_irr),.isr(s_isr),.imr(s_imr),.initialized(s_init),.ack_phase(s_phase),.operations(s_ops),.acknowledges(s_acks),
  .sp(1'b0),.cas_in(cas),.cas_out(s_cas_out),.cas_drive(s_cas_drive),.rsp_drive(s_drive));
 // CAS0-2 are low when the master does not drive them (pins); the slave
 // compares them with its ID.
 /* verilator lint_off UNUSEDSIGNAL */
 wire unused=&{1'b0,m_cas_drive,s_cas_drive,s_cas_out,m_rsp_inta,s_rsp_inta,port[15:8],port[6:1]};
 /* verilator lint_on UNUSEDSIGNAL */
 localparam [1:0] IDLE=0,IO_WAIT=1,ACK_WAIT=2,ACK_DONE=3;
 reg [1:0] state;reg ack_phase;reg [7:0] ack_vector;reg icw1_no_icw4;
 wire u=port[7];
 assign idle=state==IDLE&&!reset;
 // An INTA pulse starts when the CPU presents it and no access is in flight.
 wire start_ack=state==IDLE&&inta_strobe&&!access&&m_ready&&s_ready;
 assign inta_ready=state==ACK_DONE&&ack_phase==inta_phase;
 assign vector=ack_vector;
 always @(posedge clk)begin
  m_valid<=0;s_valid<=0;c_end<=0;done<=0;
  if(reset)begin state<=IDLE;ack_phase<=0;ack_vector<=8'hff;rdata<=0;error<=0;c_write<=0;c_address<=0;c_inta<=0;c_wdata<=0;icw1_no_icw4<=0;end
  else case(state)
   IDLE:if(access)begin
     m_valid<=!u;s_valid<=u;c_write<=writing;c_address<=port[0];c_inta<=0;c_wdata<=wdata;
     icw1_no_icw4<=writing&&!port[0]&&wdata[4]&&!wdata[0];state<=IO_WAIT;
    end else if(start_ack)begin
     m_valid<=1;s_valid<=1;c_write<=0;c_address<=0;c_inta<=1;ack_phase<=inta_phase;state<=ACK_WAIT;
    end
   IO_WAIT:if(m_rsp_valid||s_rsp_valid)begin
     done<=1;rdata<=u?s_rdata:m_rdata;
     error<=(u?s_error:m_error)&&GUEST_SAFE==0&&!(OPTIONAL_ICW4!=0&&icw1_no_icw4)?2'd2:2'd0;
     state<=IDLE;
    end
   // Both chips answer each pulse. On the second, the chip with rsp_drive
   // puts the vector on the data bus; with none the bus reads FFh, with two
   // (a wrong slave ID 0) a driven 0 wins.
   ACK_WAIT:if(m_rsp_valid&&s_rsp_valid)begin
     if(ack_phase)ack_vector<=(m_drive?m_rdata:8'hff)&(s_drive?s_rdata:8'hff);
     state<=ACK_DONE;
    end
   // The CPU takes the pulse; the end of the second is the trailing edge
   // that ends the sequence (AEOI, CAS released).
   ACK_DONE:if(inta_strobe&&inta_ready)begin c_end<=ack_phase;state<=IDLE;end
  endcase
 end
 end endgenerate
endmodule
