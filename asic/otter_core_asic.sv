`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: otter_core_asic
// Description:
//   Top of the ASIC block (build with OTTER_ASIC and OTTER_ASIC_SYNTH defined):
//   the core and its caches, with the instruction memories, data memory and
//   MMIO block outside. The FPGA-only ports are tied off here: no host program
//   loading, and the IO bus belongs to the MMIO block.
//////////////////////////////////////////////////////////////////////////////////
module otter_core_asic (
    input  logic CLK,
    input  logic RESET,
    input  logic INTR,

    output logic [31:0] IMEM_ADDR,
    output logic [31:0] IPRE_ADDR,
    input  logic [26:0] IMEM_LINE,
    input  logic [26:0] IPRE_LINE,
    input  logic [255:0] IMEM_WORDS,
    input  logic [255:0] IPRE_WORDS,

    output logic MEM_RDEN,
    output logic MEM_WE,
    output logic [31:0] MEM_ADDR,
    output logic [31:0] MEM_DIN,
    output logic [1:0] MEM_SIZE,
    output logic MEM_SIGN,
    input  logic [31:0] MEM_DOUT,
    input  logic MEM_TIMER_INT
);
    OTTER_MCU CORE (
        .CLK(CLK),
        .INTR(INTR),
        .RESET(RESET),
        .IOBUS_IN(32'b0),
        .IOBUS_READY(1'b1),
        .IOBUS_RD(),
        .IOBUS_SIZE(),
        .XMEM_REQ(),
        .XMEM_WE(),
        .XMEM_BURST(),
        .XMEM_ADDR(),
        .XMEM_WDATA(),
        .XMEM_WSTRB(),
        .XMEM_READY(1'b0),
        .XMEM_RVALID(1'b0),
        .XMEM_RDATA(32'b0),
        .XMEM_IDLE(1'b1), .XMEM_INVAL(1'b0), .XMEM_INVAL_READY(),
        .IOBUS_WR(),
        .IOBUS_OUT(),
        .IOBUS_ADDR(),
        .IMEM_ADDR(IMEM_ADDR),
        .IPRE_ADDR(IPRE_ADDR),
        .IMEM_LINE(IMEM_LINE),
        .IPRE_LINE(IPRE_LINE),
        .IMEM_WORDS(IMEM_WORDS),
        .IPRE_WORDS(IPRE_WORDS),
        .MEM_RDEN(MEM_RDEN),
        .MEM_WE(MEM_WE),
        .MEM_ADDR(MEM_ADDR),
        .MEM_DIN(MEM_DIN),
        .MEM_SIZE(MEM_SIZE),
        .MEM_SIGN(MEM_SIGN),
        .MEM_DOUT(MEM_DOUT),
        .MEM_TIMER_INT(MEM_TIMER_INT),
        .LOAD_EN(1'b0),
        .LOAD_WE(1'b0),
        .LOAD_RE(1'b0),
        .LOAD_ADDR(32'b0),
        .LOAD_DATA(32'b0),
        .LOAD_RDATA()
    );
endmodule
