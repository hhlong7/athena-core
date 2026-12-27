`timescale 1ns / 1ps

// Testbench for the out-of-order OTTER core.
//
//   +PASS_SSEG=N / +FAIL_SSEG=N   stop when the program writes N to the
//                                 seven-segment register
//   +MAX_CYCLES=N                 time out after N cycles
//   +COMMIT_LOG=file              retirement trace for tools/lockstep.py
//   +VERBOSE_COMMIT               print every committed instruction
//   +VERBOSE_LSU                  print store-buffer and atomic events
//   +VERBOSE_MMIO                 print every MMIO write
//   +STATS                        machine-readable TB lines instead of the report
//   +PIPE_TRACE=file              one JSON line per cycle with the pipeline's
//                                 state (fetch queue, dispatch, stations,
//                                 issue, execution, CDBs, ROB, commit) for
//                                 tools/pipeline_viz.py; +PIPE_TRACE_MAX=N
//                                 stops tracing after N cycles (default 400)
module tb_core;
    import ooo_pkg::*;

    localparam logic [31:0] LEDS_ADDR = 32'h1100_0020;
    localparam logic [31:0] SSEG_ADDR = 32'h1100_0040;
    localparam logic [3:0] ATOMIC_SC = 4'd2;

    logic clk = 1'b0;
    logic reset = 1'b1;
    logic [31:0] iobus_in;
    logic iobus_wr, iobus_rd, iobus_ready;
    logic [1:0] iobus_size;
    logic [31:0] iobus_out;
    logic [31:0] iobus_addr;

    int cycle_count = 0;
    int max_cycles = 200000;
    int signed pass_sseg;
    int signed fail_sseg;
    bit pass_sseg_valid, fail_sseg_valid;
    bit verbose_commit, verbose_lsu, verbose_mmio, print_stats;
    string run_status = "STOPPED";

    logic [31:0] last_sseg = 32'b0;
    logic [31:0] last_leds = 32'b0;

    // Event counters (the core's CSR counters supply cycles, retired
    // instructions, and the HPM events).
    int fetch_count, load_count, l2_hit_count, l2_miss_count, dcache_hit_count;
    int dual_dispatch_count, dual_commit_count, rob_full_cycles, lsu_busy_cycles;
    int branch_unit_count, cdb_conflict_cycles, mispredict_count, flush_count;
    int trap_count, interrupt_count, mret_count, fence_wait_cycles;
    int storebuf_enqueue_count, storebuf_forward_count, storebuf_drain_count;
    int storebuf_full_cycles, storebuf_conflict_cycles, sq_forward_count;
    int atomic_commit_count, atomic_write_count, atomic_sc_success_count, atomic_sc_fail_count;
    int reservation_set_count, reservation_clear_count;
    // Branch-recovery coverage: what each squash actually removed.
    int rec_store_squash, rec_load_squash, rec_memq_squash, rec_fp_squash, rec_fdiv_kill;
    int rec_nested, rec_rs_squash;
    // Dispatch-stall attribution (first matching cause per cycle).
    int st_recover, st_serial, st_intr, st_rob, st_rs_alu, st_rs_br, st_rs_mem, st_rs_fp, st_other;
    int fe_empty_cycles, slot1_empty_cycles, slot1_blocked_cycles;
    // Mispredict types: conditional branch predicted not-taken / taken
    // wrongly, jal, return (jalr via the RAS), other jalr.
    int mp_br_nt, mp_br_t, mp_jal, mp_ret, mp_jalr;

    int commit_fd = 0;
    string commit_log_path;

`ifdef OTTER_ASIC
    // The ASIC block has its memories outside; put the same ones around it.
    logic [31:0] imem_addr, ipre_addr, mem_addr, mem_din, mem_dout;
    logic [26:0] imem_line, ipre_line;
    logic [255:0] imem_words, ipre_words;
    logic mem_rden, mem_we, mem_sign, mem_timer_int;
    logic [1:0] mem_size;

    imem IMEM_OUTSIDE (.CLK(clk), .a(imem_addr), .snoop_we(mem_we), .snoop_addr(mem_addr),
        .snoop_wdata(mem_din), .snoop_size(mem_size), .line_q(imem_line),
        .w0(imem_words[31:0]), .w1(imem_words[63:32]), .w2(imem_words[95:64]), .w3(imem_words[127:96]),
        .w4(imem_words[159:128]), .w5(imem_words[191:160]), .w6(imem_words[223:192]), .w7(imem_words[255:224]));
    imem IPRE_OUTSIDE (.CLK(clk), .a(ipre_addr), .snoop_we(mem_we), .snoop_addr(mem_addr),
        .snoop_wdata(mem_din), .snoop_size(mem_size), .line_q(ipre_line),
        .w0(ipre_words[31:0]), .w1(ipre_words[63:32]), .w2(ipre_words[95:64]), .w3(ipre_words[127:96]),
        .w4(ipre_words[159:128]), .w5(ipre_words[191:160]), .w6(ipre_words[223:192]), .w7(ipre_words[255:224]));
    Memory OTTER_MEMORY (.MEM_RST(reset), .MEM_CLK(clk), .MEM_RDEN2(mem_rden), .MEM_WE2(mem_we),
        .MEM_ADDR2(mem_addr), .MEM_DIN2(mem_din), .MEM_SIZE(mem_size), .MEM_SIGN(mem_sign),
        .IO_IN(iobus_in), .IO_WR(iobus_wr), .MEM_DOUT2(mem_dout), .MEM_TIMER_INTERRUPT(mem_timer_int));
    assign iobus_out = mem_din;
    assign iobus_addr = mem_addr;
    `define TB_MEMORY OTTER_MEMORY
`else
    `define TB_MEMORY dut.OTTER_MEMORY
`endif

    // External memory (compile with -DOTTER_XMEM): 64 KB at 0x8000_0000, loaded
    // from Test_XMem.mem. Every request and every word waits 0 to +XMEM_WAIT
    // cycles, and writes are taken before they reach memory, as on a real bus.
`ifdef OTTER_XMEM
    localparam bit XMEM = 1'b1;
`else
    localparam bit XMEM = 1'b0;
`endif
    logic xmem_req, xmem_we, xmem_burst, xmem_ready, xmem_rvalid, xmem_idle;
    logic [31:0] xmem_addr, xmem_wdata, xmem_rdata;
    logic [3:0] xmem_wstrb;
    logic xmem_inval, xmem_inval_ready;

    OTTER_MCU #(.XMEM(XMEM)) dut (
        .CLK(clk),
        .INTR(1'b0),
        .RESET(reset),
        .IOBUS_IN(iobus_in),
        .IOBUS_READY(iobus_ready),
        .IOBUS_RD(iobus_rd),
        .IOBUS_SIZE(iobus_size),
        .XMEM_REQ(xmem_req), .XMEM_WE(xmem_we), .XMEM_BURST(xmem_burst), .XMEM_ADDR(xmem_addr),
        .XMEM_WDATA(xmem_wdata), .XMEM_WSTRB(xmem_wstrb), .XMEM_READY(xmem_ready),
        .XMEM_RVALID(xmem_rvalid), .XMEM_RDATA(xmem_rdata), .XMEM_IDLE(xmem_idle),
        .XMEM_INVAL(xmem_inval), .XMEM_INVAL_READY(xmem_inval_ready),
`ifdef OTTER_ASIC
        .IOBUS_WR(),
        .IOBUS_OUT(),
        .IOBUS_ADDR(),
        .IMEM_ADDR(imem_addr), .IPRE_ADDR(ipre_addr),
        .IMEM_LINE(imem_line), .IPRE_LINE(ipre_line),
        .IMEM_WORDS(imem_words), .IPRE_WORDS(ipre_words),
        .MEM_RDEN(mem_rden), .MEM_WE(mem_we), .MEM_ADDR(mem_addr), .MEM_DIN(mem_din),
        .MEM_SIZE(mem_size), .MEM_SIGN(mem_sign), .MEM_DOUT(mem_dout), .MEM_TIMER_INT(mem_timer_int),
`else
        .IOBUS_WR(iobus_wr),
        .IOBUS_OUT(iobus_out),
        .IOBUS_ADDR(iobus_addr),
`endif
        .LOAD_EN(1'b0),
        .LOAD_WE(1'b0),
        .LOAD_RE(1'b0),
        .LOAD_ADDR(32'b0),
        .LOAD_DATA(32'b0),
        .LOAD_RDATA()
    );

    always #5 clk = ~clk;

`ifdef OTTER_XMEM
    logic [31:0] xmem_words [0:16383];
    int xmem_wait_max = 3;
    int xmem_inval_every = 0;       // +XMEM_INVAL=n: clear the data cache about every n cycles
    int xmem_invals = 0;
    int xmem_left = 0, xmem_beats = 0;
    int xmem_reads = 0, xmem_writes = 0;
    logic xmem_pend_we = 1'b0, xmem_held_q = 1'b0;
    logic [3:0] xmem_pend_strb;
    logic [31:0] xmem_pend_addr, xmem_pend_data, xmem_rand = 32'h9E37_79B9;
    logic [66:0] xmem_request_q;

    initial begin
        void'($value$plusargs("XMEM_WAIT=%d", xmem_wait_max));
        void'($value$plusargs("XMEM_INVAL=%d", xmem_inval_every));
        $readmemh("Test_XMem.mem", xmem_words);
    end
    assign xmem_idle = xmem_beats == 0 && !xmem_pend_we;
    assign xmem_ready = xmem_idle && xmem_left == 0;
    assign xmem_rvalid = xmem_beats != 0 && xmem_left == 0;
    assign xmem_rdata = xmem_rvalid ? xmem_words[xmem_pend_addr[15:2]] : 32'hDEAD_BEEF;

    always @(posedge clk) begin
        xmem_rand <= {xmem_rand[30:0], xmem_rand[31] ^ xmem_rand[21] ^ xmem_rand[1] ^ xmem_rand[0]};
        if (reset) begin
            xmem_left <= 0; xmem_beats <= 0; xmem_pend_we <= 1'b0;
        end else if (xmem_left != 0) begin
            xmem_left <= xmem_left - 1;
        end else begin
            if (xmem_req && xmem_ready) begin
                if (xmem_addr[31:16] != 16'h8000)
                    $display("ASSERT_FAIL external memory address 0x%08x out of range cycle=%0d", xmem_addr, cycle_count);
                xmem_pend_addr <= xmem_addr;
                xmem_pend_data <= xmem_wdata;
                xmem_pend_strb <= xmem_wstrb;
                xmem_pend_we <= xmem_we;
                xmem_beats <= xmem_we ? 0 : xmem_burst ? 8 : 1;
                if (xmem_we) xmem_writes <= xmem_writes + 1; else xmem_reads <= xmem_reads + 1;
            end else if (xmem_rvalid) begin
                xmem_beats <= xmem_beats - 1;
                xmem_pend_addr <= xmem_pend_addr + 32'd4;
            end else if (xmem_pend_we) begin
                for (int i = 0; i < 4; i++)
                    if (xmem_pend_strb[i]) xmem_words[xmem_pend_addr[15:2]][i*8 +: 8] <= xmem_pend_data[i*8 +: 8];
                xmem_pend_we <= 1'b0;
            end
            xmem_left <= int'(xmem_rand[15:0]) % (xmem_wait_max + 1);
        end
        // The program must not notice that its cached lines disappear.
        if (reset) xmem_inval <= 1'b0;
        else if (xmem_inval) begin
            if (xmem_inval_ready) begin xmem_inval <= 1'b0; xmem_invals <= xmem_invals + 1; end
        end else if (xmem_inval_every != 0)
            xmem_inval <= int'(xmem_rand[30:16]) % xmem_inval_every == 0;
        if (!reset && dut.commit0 && dut.h0.sys_fence && !xmem_idle)
            $display("ASSERT_FAIL fence retired before the last external write finished cycle=%0d", cycle_count);
        xmem_held_q <= xmem_req && !xmem_ready && !reset;
        xmem_request_q <= {xmem_req, xmem_we, xmem_burst, xmem_addr, xmem_we ? xmem_wdata : 32'b0};
        if (xmem_held_q && !reset &&
            {xmem_req, xmem_we, xmem_burst, xmem_addr, xmem_we ? xmem_wdata : 32'b0} !== xmem_request_q)
            $display("ASSERT_FAIL external memory request changed while waiting cycle=%0d", cycle_count);
    end
`else
    assign xmem_inval = 1'b0;
    assign xmem_ready = 1'b0;
    assign xmem_rvalid = 1'b0;
    assign xmem_rdata = 32'b0;
    assign xmem_idle = 1'b1;
`endif

    // ---- slow device ---------------------------------------------------------
    // Eight words at DEV_ADDR; other device addresses read 0. With +IO_WAIT=n
    // every device access waits 0..n cycles (the timer never does). While it
    // waits, the data is garbage and the request must not change.
    localparam logic [31:0] DEV_ADDR = 32'h1100_0200;
    int io_wait_max = 0;
    int io_left = 0;
    int io_wait_cycles = 0, io_squashed_hold_cycles = 0;
    logic [31:0] io_rand = 32'h2545_F491;
    logic [31:0] dev_word [0:7];
    logic io_req, io_dev_sel, io_held_q = 1'b0;
    logic [67:0] io_request, io_request_q;

    assign io_req = (iobus_rd || iobus_wr) && iobus_addr[31:16] != 16'h0200;
    assign io_dev_sel = iobus_addr[31:5] == DEV_ADDR[31:5];
    assign iobus_ready = !io_req || io_left == 0;
    assign iobus_in = !iobus_ready ? 32'hDEAD_BEEF : io_dev_sel ? dev_word[iobus_addr[4:2]] : 32'b0;
    assign io_request = {iobus_rd, iobus_wr, iobus_size, iobus_addr, iobus_wr ? iobus_out : 32'b0};

    initial void'($value$plusargs("IO_WAIT=%d", io_wait_max));

    always @(posedge clk) begin
        io_rand <= {io_rand[30:0], io_rand[31] ^ io_rand[21] ^ io_rand[1] ^ io_rand[0]};
        io_held_q <= io_req && !iobus_ready && !reset;
        io_request_q <= io_request;
        if (io_req && !reset) begin
            if (!iobus_ready) begin
                io_left <= io_left - 1;
                io_wait_cycles <= io_wait_cycles + 1;
                if (iobus_rd && dut.OTTER_LSU.ld.squashed && !dut.OTTER_LSU.sb_empty)
                    io_squashed_hold_cycles <= io_squashed_hold_cycles + 1;
            end else begin
                io_left <= int'(io_rand[15:0]) % (io_wait_max + 1);
                if (iobus_wr && io_dev_sel) dev_word[iobus_addr[4:2]] <= iobus_out;
            end
        end
        if (io_held_q && !reset && io_request !== io_request_q)
            $display("ASSERT_FAIL device request changed while waiting cycle=%0d was=0x%h now=0x%h",
                     cycle_count, io_request_q, io_request);
    end

    initial begin
        void'($value$plusargs("MAX_CYCLES=%d", max_cycles));
        pass_sseg_valid = $value$plusargs("PASS_SSEG=%d", pass_sseg);
        fail_sseg_valid = $value$plusargs("FAIL_SSEG=%d", fail_sseg);
        verbose_commit = $test$plusargs("VERBOSE_COMMIT");
        verbose_lsu = $test$plusargs("VERBOSE_LSU");
        verbose_mmio = $test$plusargs("VERBOSE_MMIO");
        print_stats = $test$plusargs("STATS");

        if ($value$plusargs("COMMIT_LOG=%s", commit_log_path)) begin
            commit_fd = $fopen(commit_log_path, "w");
            if (commit_fd == 0)
                $fatal(1, "TB could not open COMMIT_LOG=%s", commit_log_path);
        end

        repeat (8) @(posedge clk);
        reset = 1'b0;
    end

    // ---- Retirement trace ---------------------------------------------------
    // Sampled at the posedge before state updates: a ROB entry retires on this
    // edge when commit0/commit1 is high. The logged value is the write-port
    // data. The register files write on this same edge, so the array is read
    // back one cycle later to prove the write landed (except a slot-0 write
    // that slot 1 overwrote in the same cycle). FP registers are 32-63.
    // Register writes retired last cycle, checked against the arrays now.
    int pend_n = 0;
    bit pend_fp [2];
    logic [4:0] pend_rd [2];
    logic [31:0] pend_val [2], pend_pc [2];

    task automatic check_landed();
        for (int k = 0; k < pend_n; k++) begin
            logic [31:0] stored;
            stored = pend_fp[k] ? dut.OTTER_FP_REG_FILE.ram[pend_rd[k]] : dut.OTTER_REG_FILE.ram[pend_rd[k]];
            if (stored !== pend_val[k])
                $display("ASSERT_FAIL register write did not land pc=0x%08x rd=%0d port=0x%08x array=0x%08x",
                         pend_pc[k], pend_fp[k] ? 32 + pend_rd[k] : pend_rd[k], pend_val[k], stored);
        end
        pend_n = 0;
    endtask

    task automatic log_retire(input rob_entry_t e, input logic [31:0] written, input bit shadowed);
        int rd_id;
        logic [31:0] value;
        rd_id = 0;
        value = 32'b0;
        if (e.wr_fp) begin
            rd_id = 32 + e.rd;
            value = written;
        end else if (e.wr_int) begin
            rd_id = e.rd;
            value = written;
        end
        if ((e.wr_fp || (e.wr_int && e.rd != 5'd0)) && !shadowed) begin
            pend_fp[pend_n] = e.wr_fp;
            pend_rd[pend_n] = e.rd;
            pend_val[pend_n] = value;
            pend_pc[pend_n] = e.pc;
            pend_n++;
        end
        if (commit_fd != 0)
            $fdisplay(commit_fd, "R %08x %0d %08x", e.pc, rd_id, value);
        if (verbose_commit)
            $display("COMMIT cycle=%0d pc=0x%08x ir=0x%08x rd=%0d value=0x%08x", cycle_count, e.pc, e.ir, rd_id, value);
    endtask

    always @(posedge clk) begin
        if (!reset) begin
            check_landed();
            if (dut.commit0)
                log_retire(dut.h0, dut.h0.wr_fp ? dut.h0.value : dut.commit0_value,
                           dut.commit1 && dut.h0.rd == dut.h1.rd &&
                           ((dut.h0.wr_int && dut.h1.wr_int) || (dut.h0.wr_fp && dut.h1.wr_fp)));
            if (dut.commit1) log_retire(dut.h1, dut.h1.value, 1'b0);
            if (commit_fd != 0) begin
                if (dut.atomic_commit_valid && dut.atomic_commit_write)
                    $fdisplay(commit_fd, "S %08x %08x 2", dut.atomic_commit_addr, dut.atomic_commit_new_word);
                if (dut.lsu_commit_store)
                    $fdisplay(commit_fd, "S %08x %08x %0d", dut.OTTER_LSU.sq_oldest.addr,
                              dut.OTTER_LSU.sq_oldest.data, dut.OTTER_LSU.sq_oldest.size);
            end
        end
    end

    // ---- Event counting and checks -------------------------------------------
    // ---- pipeline trace (+PIPE_TRACE) -------------------------------------------
    // Sampled at the falling edge, when every signal of the cycle has settled.
    int pipe_fd = 0;
    int pipe_max = 400;
    initial begin
        string pipe_file;
        if ($value$plusargs("PIPE_TRACE=%s", pipe_file))
            pipe_fd = $fopen(pipe_file, "w");
        void'($value$plusargs("PIPE_TRACE_MAX=%d", pipe_max));
    end

    function automatic string trace_entry(input string unit, input int tag);
        return $sformatf("[\"%s\",%0d]", unit, tag);
    endfunction

    `define TRACE_RS(rs, name) \
        s = {s, (s_first ? "" : ","), "\"", name, "\":["}; \
        s_first = 0; \
        first = 1; \
        for (int i = 0; i < $size(rs.slots); i++) \
            if (rs.slots[i].valid) begin \
                s = {s, (first ? "" : ","), $sformatf("[%0d,%0d,%0d]", rs.slots[i].tag, \
                     rs.slots[i].src1_ready, rs.slots[i].src2_ready)}; \
                first = 0; \
            end \
        s = {s, "]"};

    `define TRACE_ADD(list, item) \
        list = {list, (list == "" ? "" : ","), item};

    always @(negedge clk) begin
        if (pipe_fd != 0 && !reset && cycle_count < pipe_max) begin
            string s, d, iss, ex, cdb, cm;
            bit first, s_first;
            logic [15:0] done_bits;

            d = "";
            if (dut.dispatch0)
                `TRACE_ADD(d, $sformatf("[%0d,%0d,%0d]", dut.tag0, dut.if_id.pc, dut.if_id.ir))
            if (dut.dispatch1)
                `TRACE_ADD(d, $sformatf("[%0d,%0d,%0d]", dut.tag1, dut.if1_if2.pc, dut.if1_if2.ir))

            // Instructions starting execution this cycle.
            iss = "";
            if (dut.alu_issue) `TRACE_ADD(iss, trace_entry("ALU0", dut.alu_sel.tag))
            if (dut.alu1_issue) `TRACE_ADD(iss, trace_entry("ALU1", dut.alu1_sel.tag))
            if (dut.br_issue) `TRACE_ADD(iss, trace_entry("BR", dut.br_sel.tag))
            if (dut.OTTER_LSU.head_take) `TRACE_ADD(iss, trace_entry("LSU", dut.OTTER_LSU.head.tag))
            if (dut.imul_issue && dut.imul_advance) `TRACE_ADD(iss, trace_entry("MUL", dut.imul_e.tag))
            if (dut.idiv_start) `TRACE_ADD(iss, trace_entry("DIV", dut.idiv_e.tag))
            if (dut.fadd_issue && dut.fadd_advance) `TRACE_ADD(iss, trace_entry("FADD", dut.fadd_e.tag))
            if (dut.fmul_issue && dut.fmul_advance) `TRACE_ADD(iss, trace_entry("FMUL", dut.fmul_e.tag))
            if (dut.fdiv_start) `TRACE_ADD(iss, trace_entry("FDIV", dut.fdiv_e.tag))

            // Instructions inside a unit (executing, or holding a result).
            ex = "";
            if (dut.alu_e.valid) `TRACE_ADD(ex, trace_entry("ALU0", dut.alu_e.tag))
            if (dut.alu1_e.valid) `TRACE_ADD(ex, trace_entry("ALU1", dut.alu1_e.tag))
            if (dut.br_e.valid) `TRACE_ADD(ex, trace_entry("BR", dut.br_e.tag))
            if (dut.OTTER_LSU.ld.valid && !dut.OTTER_LSU.ld.squashed)
                `TRACE_ADD(ex, trace_entry("LSU", dut.OTTER_LSU.ld.tag))
            if (dut.OTTER_LSU.out_q.valid) `TRACE_ADD(ex, trace_entry("LSU", dut.OTTER_LSU.out_q.tag))
            if (dut.imul_live1) `TRACE_ADD(ex, trace_entry("MUL", dut.imul_tag1))
            if (dut.imul_live2) `TRACE_ADD(ex, trace_entry("MUL", dut.imul_tag2))
            if (dut.imul_live3 && dut.imul_valid) `TRACE_ADD(ex, trace_entry("MUL", dut.imul_tag3))
            if (dut.idiv_busy) `TRACE_ADD(ex, trace_entry("DIV", dut.idiv_tag))
            if (dut.fadd_live1) `TRACE_ADD(ex, trace_entry("FADD", dut.fadd_tag1))
            if (dut.fadd_live2) `TRACE_ADD(ex, trace_entry("FADD", dut.fadd_tag2))
            if (dut.fadd_live3 && dut.fadd_valid) `TRACE_ADD(ex, trace_entry("FADD", dut.fadd_tag3))
            if (dut.fmul_live1) `TRACE_ADD(ex, trace_entry("FMUL", dut.fmul_tag1))
            if (dut.fmul_live2) `TRACE_ADD(ex, trace_entry("FMUL", dut.fmul_tag2))
            if (dut.fmul_live3 && dut.fmul_valid) `TRACE_ADD(ex, trace_entry("FMUL", dut.fmul_tag3))
            if (dut.fdiv_busy) `TRACE_ADD(ex, trace_entry("FDIV", dut.fdiv_tag))

            cdb = "";
            if (dut.cdb0.valid) `TRACE_ADD(cdb, $sformatf("[%0d,%0d]", dut.cdb0.tag, dut.cdb0.value))
            if (dut.cdb1.valid) `TRACE_ADD(cdb, $sformatf("[%0d,%0d]", dut.cdb1.tag, dut.cdb1.value))
            if (dut.cdb2.valid) `TRACE_ADD(cdb, $sformatf("[%0d,%0d]", dut.cdb2.tag, dut.cdb2.value))

            cm = "";
            if (dut.commit0) `TRACE_ADD(cm, $sformatf("%0d", dut.rob_head))
            if (dut.commit1) `TRACE_ADD(cm, $sformatf("%0d", ooo_pkg::tag_t'(dut.rob_head + 1'b1)))

            done_bits = '0;
            for (int i = 0; i < $size(dut.OTTER_ROB.entries); i++)
                done_bits[i] = dut.OTTER_ROB.entries[i].valid && dut.OTTER_ROB.entries[i].done;

            s = "";
            s_first = 1;
            `TRACE_RS(dut.RS_ALU, "ALU")
            `TRACE_RS(dut.RS_BR, "BR")
            `TRACE_RS(dut.OTTER_LSU.MEMQ, "MEM")
            `TRACE_RS(dut.RS_IMUL, "MUL")
            `TRACE_RS(dut.RS_IDIV, "DIV")
            `TRACE_RS(dut.RS_FADD, "FADD")
            `TRACE_RS(dut.RS_FMUL, "FMUL")
            `TRACE_RS(dut.RS_FDIV, "FDIV")

            $fwrite(pipe_fd, "{\"c\":%0d,\"pc\":%0d,\"fh\":%0d,\"miss\":%0d,\"fq\":[%0d,%0d],\"d\":[%s],\"rs\":{%s},\"iss\":[%s],\"ex\":[%s],\"cdb\":[%s],\"rob\":[%0d,%0d,%0d],\"cm\":[%s],\"rec\":%0d,\"fl\":%0d}\n",
                     cycle_count,
                     dut.pc_out, dut.hit, dut.miss || dut.pc_stall_cache,
                     dut.if_id.valid ? int'(dut.if_id.pc) : -1,
                     dut.if1_if2.valid ? int'(dut.if1_if2.pc) : -1,
                     d, s, iss, ex, cdb,
                     dut.rob_head, dut.rob_count, done_bits, cm,
                     dut.branch_recover ? int'(dut.recover_tag) : -1,
                     dut.flush);
        end
    end
    `undef TRACE_RS
    `undef TRACE_ADD

    always @(posedge clk) begin
        cycle_count <= cycle_count + 1;
        if (!reset) begin
            if (dut.commit1 && !dut.commit0) begin
                $display("ASSERT_FAIL second commit without the first cycle=%0d", cycle_count);
                $fatal(1);
            end
            if (dut.trap_take && dut.mret_commit) begin
                $display("ASSERT_FAIL trap and mret together cycle=%0d", cycle_count);
                $fatal(1);
            end
            if (dut.atomic_commit_valid && (dut.atomic_commit_op == ATOMIC_SC) &&
                (dut.atomic_commit_write != dut.atomic_commit_sc_success)) begin
                $display("ASSERT_FAIL SC write/success mismatch cycle=%0d", cycle_count);
                $fatal(1);
            end
            if (dut.atomic_commit_valid && dut.atomic_commit_addr < 32'h0001_0000) begin
                logic [31:0] expected;
                expected = dut.atomic_commit_write ? dut.atomic_commit_new_word : dut.atomic_commit_old_word;
                if (`TB_MEMORY.memory[dut.atomic_commit_addr[15:2]] !== expected) begin
                    $display("ATOMIC_VERIFY_FAIL addr=0x%08x expected=0x%08x", dut.atomic_commit_addr, expected);
                    $fatal(1);
                end
            end

            if (dut.hit) fetch_count <= fetch_count + 1;
            if (dut.load_complete_event) load_count <= load_count + 1;
            if (dut.dcache_hit_event) dcache_hit_count <= dcache_hit_count + 1;
            if (dut.dcache_miss_start) begin
                if (dut.l2_hit_event) l2_hit_count <= l2_hit_count + 1;
                else l2_miss_count <= l2_miss_count + 1;
            end
            if (dut.dispatch1) dual_dispatch_count <= dual_dispatch_count + 1;
            if (dut.commit1) dual_commit_count <= dual_commit_count + 1;
            if (dut.if_id.valid && dut.rob_free == 0) rob_full_cycles <= rob_full_cycles + 1;
            if (dut.lsu_busy) lsu_busy_cycles <= lsu_busy_cycles + 1;
            if (dut.br_e.valid) branch_unit_count <= branch_unit_count + 1;
            if ($countones(dut.cdb_req_valid) > $countones(dut.bus_free)) cdb_conflict_cycles <= cdb_conflict_cycles + 1;
            if (dut.branch_recover) mispredict_count <= mispredict_count + 1;
            if (dut.branch_recover) begin
                if (dut.br_e.ir[6:0] == 7'b1100011) begin
                    if (dut.br_e.predicted_taken) mp_br_t <= mp_br_t + 1;
                    else mp_br_nt <= mp_br_nt + 1;
                end else if (dut.br_e.ir[6:0] == 7'b1101111) mp_jal <= mp_jal + 1;
                else if (dut.br_e.ir[11:7] == 5'd0 && (dut.br_e.ir[19:15] == 5'd1 || dut.br_e.ir[19:15] == 5'd5)) mp_ret <= mp_ret + 1;
                else mp_jalr <= mp_jalr + 1;
            end
            if (!dut.if_id.valid) begin
                fe_empty_cycles <= fe_empty_cycles + 1;
            end else if (!dut.dispatch0) begin
                if (dut.flush || dut.branch_recover) st_recover <= st_recover + 1;
                else if (dut.serial_in_flight || (dut.sys[0] != 3'd0 && dut.rob_count != 0)) st_serial <= st_serial + 1;
                else if (dut.csr_interrupt_pending) st_intr <= st_intr + 1;
                else if (dut.rob_free == 0) st_rob <= st_rob + 1;
                else if (dut.cls[0] == ooo_pkg::CLS_ALU && dut.free_alu == 0) st_rs_alu <= st_rs_alu + 1;
                else if (dut.cls[0] == ooo_pkg::CLS_BRANCH && (dut.free_br == 0 || !dut.ckpt_avail)) st_rs_br <= st_rs_br + 1;
                else if (dut.cls[0] == ooo_pkg::CLS_MEM && dut.free_mem == 0) st_rs_mem <= st_rs_mem + 1;
                else if ((dut.cls[0] == ooo_pkg::CLS_FPADD && dut.free_fadd == 0) ||
                         (dut.cls[0] == ooo_pkg::CLS_FPMUL && dut.free_fmul == 0) ||
                         (dut.cls[0] == ooo_pkg::CLS_FPDIV && dut.free_fdiv == 0)) st_rs_fp <= st_rs_fp + 1;
                else st_other <= st_other + 1;
            end else if (!dut.dispatch1) begin
                if (!dut.if1_if2.valid) slot1_empty_cycles <= slot1_empty_cycles + 1;
                else slot1_blocked_cycles <= slot1_blocked_cycles + 1;
            end
            if (dut.branch_recover) begin : recovery_cov
                ooo_pkg::tag_t rt, hd;
                bit memq, rs, nested;
                rt = dut.recover_tag;
                hd = dut.rob_head;
                if (dut.OTTER_LSU.sq_keep < dut.OTTER_LSU.sq_count) rec_store_squash <= rec_store_squash + 1;
                if (dut.OTTER_LSU.ld.valid && tag_younger(dut.OTTER_LSU.ld.tag, rt, hd)) rec_load_squash <= rec_load_squash + 1;
                if ((dut.fadd_live1 && tag_younger(dut.fadd_tag1, rt, hd)) || (dut.fadd_live2 && tag_younger(dut.fadd_tag2, rt, hd)) ||
                    (dut.fadd_valid && dut.fadd_live3 && tag_younger(dut.fadd_tag3, rt, hd)) ||
                    (dut.fmul_live1 && tag_younger(dut.fmul_tag1, rt, hd)) || (dut.fmul_live2 && tag_younger(dut.fmul_tag2, rt, hd)) ||
                    (dut.fmul_valid && dut.fmul_live3 && tag_younger(dut.fmul_tag3, rt, hd)))
                    rec_fp_squash <= rec_fp_squash + 1;
                if (dut.fdiv_kill) rec_fdiv_kill <= rec_fdiv_kill + 1;
                memq = 1'b0;
                for (int i = 0; i < $size(dut.OTTER_LSU.MEMQ.slots); i++)
                    if (dut.OTTER_LSU.MEMQ.slots[i].valid && tag_younger(dut.OTTER_LSU.MEMQ.slots[i].tag, rt, hd)) memq = 1'b1;
                if (memq) rec_memq_squash <= rec_memq_squash + 1;
                rs = 1'b0;
                for (int i = 0; i < $size(dut.RS_ALU.slots); i++)
                    if (dut.RS_ALU.slots[i].valid && tag_younger(dut.RS_ALU.slots[i].tag, rt, hd)) rs = 1'b1;
                if (rs) rec_rs_squash <= rec_rs_squash + 1;
                nested = 1'b0;
                for (int k = 0; k < ooo_pkg::CKPTS; k++)
                    if (dut.ckpt_used[k] && tag_younger(dut.ckpt_owner[k], rt, hd)) nested = 1'b1;
                if (nested) rec_nested <= rec_nested + 1;
            end
            if (dut.flush || dut.branch_recover) flush_count <= flush_count + 1;
            if (dut.trap_take) trap_count <= trap_count + 1;
            if (dut.interrupt_take) interrupt_count <= interrupt_count + 1;
            if (dut.mret_commit) mret_count <= mret_count + 1;
            // Same as the hardware counter: a fence waiting at dispatch for older
            // instructions, or at commit for the store buffer to drain.
            if (dut.fence_wait || dut.fence_dispatch_wait) fence_wait_cycles <= fence_wait_cycles + 1;
            if (dut.storebuf_enqueue_event) storebuf_enqueue_count <= storebuf_enqueue_count + 1;
            if (dut.storebuf_forward_event) storebuf_forward_count <= storebuf_forward_count + 1;
            if (dut.OTTER_LSU.sq_forward_take) sq_forward_count <= sq_forward_count + 1;
            if (dut.storebuf_drain_event) storebuf_drain_count <= storebuf_drain_count + 1;
            if (dut.h0_ready_store_blocked) storebuf_full_cycles <= storebuf_full_cycles + 1;
            if (dut.storebuf_conflict_event) storebuf_conflict_cycles <= storebuf_conflict_cycles + 1;
            if (dut.atomic_commit_valid) begin
                atomic_commit_count <= atomic_commit_count + 1;
                if (dut.atomic_commit_write) atomic_write_count <= atomic_write_count + 1;
                if (dut.atomic_commit_op == ATOMIC_SC) begin
                    if (dut.atomic_commit_sc_success) atomic_sc_success_count <= atomic_sc_success_count + 1;
                    else atomic_sc_fail_count <= atomic_sc_fail_count + 1;
                end
            end
            if (dut.reservation_set_event) reservation_set_count <= reservation_set_count + 1;
            if (dut.reservation_clear_event) reservation_clear_count <= reservation_clear_count + 1;

            if (verbose_lsu) begin
                if (dut.storebuf_enqueue_event)
                    $display("SB_ENQ cycle=%0d addr=0x%08x data=0x%08x", cycle_count,
                             dut.OTTER_LSU.sq_oldest.addr, dut.OTTER_LSU.sq_oldest.data);
                if (dut.atomic_commit_valid)
                    $display("ATOMIC cycle=%0d op=%0d addr=0x%08x old=0x%08x new=0x%08x write=%0b",
                             cycle_count, dut.atomic_commit_op, dut.atomic_commit_addr,
                             dut.atomic_commit_old_word, dut.atomic_commit_new_word, dut.atomic_commit_write);
            end
        end
    end

    // ---- MMIO monitor (pass/fail via the seven-segment register) -------------
    always @(posedge clk) begin
        #1;
        if (`TB_MEMORY.IO_WR && iobus_ready) begin
            if (dut.mem_addr2_dc == LEDS_ADDR) begin
                last_leds <= dut.mem_din2_dc;
                if (verbose_mmio)
                    $display("MMIO LEDS cycle=%0d data=0x%08x", cycle_count, dut.mem_din2_dc);
            end else if (dut.mem_addr2_dc == SSEG_ADDR) begin
                last_sseg <= dut.mem_din2_dc;
                if (verbose_mmio)
                    $display("MMIO SSEG cycle=%0d data=0x%08x signed=%0d", cycle_count, dut.mem_din2_dc, $signed(dut.mem_din2_dc));
                if (fail_sseg_valid && ($signed(dut.mem_din2_dc) == fail_sseg)) begin
                    $display("TB FAIL matched fail_sseg=%0d at cycle=%0d", fail_sseg, cycle_count);
                    run_status = "FAIL";
                    $fatal(1);
                end
                if (pass_sseg_valid && ($signed(dut.mem_din2_dc) == pass_sseg)) begin
                    $display("TB PASS matched pass_sseg=%0d at cycle=%0d", pass_sseg, cycle_count);
                    run_status = "PASS";
                    $finish(0);
                end
            end else if (verbose_mmio) begin
                $display("MMIO WRITE cycle=%0d addr=0x%08x data=0x%08x", cycle_count, dut.mem_addr2_dc, dut.mem_din2_dc);
            end
        end

        if (cycle_count >= max_cycles) begin
            $display("TB TIMEOUT cycle=%0d last_sseg=0x%08x pc=0x%08x rob_count=%0d head_pc=0x%08x head_done=%0b",
                     cycle_count, last_sseg, dut.pc_out, dut.rob_count, dut.h0.pc, dut.h0.done);
            run_status = "TIMEOUT";
            $finish(0);
        end
    end

    function automatic real percent(input longint part, input longint whole);
        return (whole == 0) ? 0.0 : (100.0 * part) / whole;
    endfunction

    // ---- End of run ------------------------------------------------------------
    // Cycle, retire, and HPM event counts come from the core's own CSR counters
    // (mcycle, minstret, mhpmcounter3..17), so they match what software reads.
    // ---- Microarchitectural invariants (every cycle) -----------------------
    // Spike only sees architectural results; these catch bookkeeping bugs that
    // lucky timing would hide: a stale rename, a lost wake-up, a leaked
    // checkpoint or store-queue entry. Failures print ASSERT_FAIL (the
    // regression and lockstep flows fail on it); the first 20 are reported.
    int inv_fail_count = 0;

    function automatic bit rob_live(ooo_pkg::tag_t t);
        // t names an allocated ROB entry (inside [head, head + used)).
        rob_live = (ooo_pkg::tag_t'(t - dut.OTTER_ROB.head) < dut.OTTER_ROB.used) &&
                   dut.OTTER_ROB.entries[t].valid;
    endfunction

    // Some CDB carries this tag this cycle.
    function automatic bit cdb_carries(ooo_pkg::tag_t t);
        cdb_carries = (dut.cdb0.valid && dut.cdb0.tag == t) || (dut.cdb1.valid && dut.cdb1.tag == t) ||
                      (dut.cdb2.valid && dut.cdb2.tag == t);
    endfunction

    task automatic inv_fail(input string what);
        if (inv_fail_count < 20)
            $display("ASSERT_FAIL invariant %s cycle=%0d", what, cycle_count);
        inv_fail_count++;
    endtask

    // A reservation-station entry must belong to a live, unfinished ROB entry;
    // a source still waiting must name a live, unfinished, older producer.
    `define CHECK_RS(rs, name) \
        for (int i = 0; i < $size(rs.slots); i++) begin \
            if (rs.slots[i].valid) begin \
                if (!rob_live(rs.slots[i].tag) || dut.OTTER_ROB.entries[rs.slots[i].tag].done) \
                    inv_fail($sformatf("%s[%0d] tag %0d not a live unfinished ROB entry", name, i, rs.slots[i].tag)); \
                if (!rs.slots[i].src1_ready && (!rob_live(rs.slots[i].src1_tag) || \
                    dut.OTTER_ROB.entries[rs.slots[i].src1_tag].done || \
                    ooo_pkg::tag_age(rs.slots[i].src1_tag, dut.rob_head) >= ooo_pkg::tag_age(rs.slots[i].tag, dut.rob_head))) \
                    inv_fail($sformatf("%s[%0d] waits on src1 tag %0d that will never broadcast", name, i, rs.slots[i].src1_tag)); \
                if (!rs.slots[i].src2_ready && (!rob_live(rs.slots[i].src2_tag) || \
                    dut.OTTER_ROB.entries[rs.slots[i].src2_tag].done || \
                    ooo_pkg::tag_age(rs.slots[i].src2_tag, dut.rob_head) >= ooo_pkg::tag_age(rs.slots[i].tag, dut.rob_head))) \
                    inv_fail($sformatf("%s[%0d] waits on src2 tag %0d that will never broadcast", name, i, rs.slots[i].src2_tag)); \
                if (rs.slots[i].src1_spec && !cdb_carries(rs.slots[i].src1_tag)) \
                    inv_fail($sformatf("%s[%0d] src1 woken early by tag %0d but its value is on no CDB", name, i, rs.slots[i].src1_tag)); \
                if (rs.slots[i].src2_spec && !cdb_carries(rs.slots[i].src2_tag)) \
                    inv_fail($sformatf("%s[%0d] src2 woken early by tag %0d but its value is on no CDB", name, i, rs.slots[i].src2_tag)); \
            end \
        end

    always @(posedge clk) begin
        if (!reset) begin : invariants
            int live;
            ooo_pkg::tag_t t;
            // ROB: occupancy matches the valid entries, all inside the window.
            live = 0;
            for (int i = 0; i < ooo_pkg::ROB_SIZE; i++) begin
                bit in_window;
                in_window = ooo_pkg::tag_t'(ooo_pkg::tag_t'(i) - dut.OTTER_ROB.head) < dut.OTTER_ROB.used;
                if (dut.OTTER_ROB.entries[i].valid) live++;
                if (dut.OTTER_ROB.entries[i].valid != in_window)
                    inv_fail($sformatf("ROB entry %0d valid=%0d but in-window=%0d", i, dut.OTTER_ROB.entries[i].valid, in_window));
            end
            if (live != dut.OTTER_ROB.used)
                inv_fail($sformatf("ROB used=%0d but %0d valid entries", dut.OTTER_ROB.used, live));

            // Rename table: a busy register names a live entry that writes it.
            for (int r = 1; r < 64; r++) begin
                if (dut.OTTER_RAT.busy[r]) begin
                    ooo_pkg::rob_entry_t re;
                    t = dut.OTTER_RAT.tags[r];
                    re = dut.OTTER_ROB.entry(t);
                    if (!rob_live(t) || re.rd != r[4:0] || (r >= 32 ? !re.wr_fp : !re.wr_int))
                        inv_fail($sformatf("RAT reg %0d busy on tag %0d which does not write it", r, t));
                end
            end
            if (dut.OTTER_RAT.busy[0])
                inv_fail("RAT x0 busy");

            `CHECK_RS(dut.RS_ALU, "RS_ALU")
            `CHECK_RS(dut.RS_BR, "RS_BR")
            `CHECK_RS(dut.RS_FADD, "RS_FADD")
            `CHECK_RS(dut.RS_FMUL, "RS_FMUL")
            `CHECK_RS(dut.RS_FDIV, "RS_FDIV")
            `CHECK_RS(dut.RS_IMUL, "RS_IMUL")
            `CHECK_RS(dut.RS_IDIV, "RS_IDIV")

            // The integer divider, while busy, works for a live, unfinished entry.
            if (dut.idiv_busy && (!rob_live(dut.idiv_tag) || dut.OTTER_ROB.entries[dut.idiv_tag].done))
                inv_fail($sformatf("integer divider busy for tag %0d, not a live unfinished entry", dut.idiv_tag));
            `CHECK_RS(dut.OTTER_LSU.MEMQ, "MEMQ")

            // Store queue: live stores, oldest first.
            for (int i = 0; i < dut.OTTER_LSU.sq_count; i++) begin
                ooo_pkg::tag_t st;
                ooo_pkg::rob_entry_t se;
                st = dut.OTTER_LSU.sq[(int'(dut.OTTER_LSU.sq_head) + i) % $size(dut.OTTER_LSU.sq)].tag;
                se = dut.OTTER_ROB.entry(st);
                if (!rob_live(st) || !se.is_store)
                    inv_fail($sformatf("store queue entry %0d tag %0d is not a live store", i, st));
                if (i > 0 && ooo_pkg::tag_age(st, dut.rob_head) <=
                    ooo_pkg::tag_age(dut.OTTER_LSU.sq[(int'(dut.OTTER_LSU.sq_head) + i - 1) % $size(dut.OTTER_LSU.sq)].tag, dut.rob_head))
                    inv_fail($sformatf("store queue out of program order at entry %0d", i));
            end

            // Execute registers hold live, unfinished instructions.
            if (dut.alu_e.valid && (!rob_live(dut.alu_e.tag) || dut.OTTER_ROB.entries[dut.alu_e.tag].done))
                inv_fail($sformatf("ALU 0 executes tag %0d, not a live unfinished entry", dut.alu_e.tag));
            if (dut.alu1_e.valid && (!rob_live(dut.alu1_e.tag) || dut.OTTER_ROB.entries[dut.alu1_e.tag].done))
                inv_fail($sformatf("ALU 1 executes tag %0d, not a live unfinished entry", dut.alu1_e.tag));
            if (dut.br_e.valid && (!rob_live(dut.br_e.tag) || dut.OTTER_ROB.entries[dut.br_e.tag].done))
                inv_fail($sformatf("branch unit executes tag %0d, not a live unfinished entry", dut.br_e.tag));

            // Load in flight (unless squashed) belongs to a live, unfinished load.
            if (dut.OTTER_LSU.ld.valid && !dut.OTTER_LSU.ld.squashed &&
                (!rob_live(dut.OTTER_LSU.ld.tag) || dut.OTTER_ROB.entries[dut.OTTER_LSU.ld.tag].done))
                inv_fail($sformatf("load stage tag %0d not a live unfinished load", dut.OTTER_LSU.ld.tag));

            // Checkpoints: held only by live, unresolved control instructions.
            for (int k = 0; k < ooo_pkg::CKPTS; k++) begin
                ooo_pkg::rob_entry_t ce;
                ce = dut.OTTER_ROB.entry(dut.ckpt_owner[k]);
                if (dut.ckpt_used[k] && (!rob_live(dut.ckpt_owner[k]) || !ce.is_control || ce.done))
                    inv_fail($sformatf("checkpoint %0d held by tag %0d, not a live unresolved branch", k, dut.ckpt_owner[k]));
            end

            // CDBs: distinct tags, each a live unfinished entry.
            if (dut.cdb0.valid && (!rob_live(dut.cdb0.tag) || dut.OTTER_ROB.entries[dut.cdb0.tag].done))
                inv_fail($sformatf("CDB0 broadcasts tag %0d, not live and unfinished", dut.cdb0.tag));
            if (dut.cdb1.valid && (!rob_live(dut.cdb1.tag) || dut.OTTER_ROB.entries[dut.cdb1.tag].done))
                inv_fail($sformatf("CDB1 broadcasts tag %0d, not live and unfinished", dut.cdb1.tag));
            if (dut.cdb2.valid && (!rob_live(dut.cdb2.tag) || dut.OTTER_ROB.entries[dut.cdb2.tag].done))
                inv_fail($sformatf("CDB2 broadcasts tag %0d, not live and unfinished", dut.cdb2.tag));
            if ((dut.cdb0.valid && dut.cdb1.valid && dut.cdb0.tag == dut.cdb1.tag) ||
                (dut.cdb0.valid && dut.cdb2.valid && dut.cdb0.tag == dut.cdb2.tag) ||
                (dut.cdb1.valid && dut.cdb2.valid && dut.cdb1.tag == dut.cdb2.tag))
                inv_fail("two CDBs broadcast the same tag");
        end
    end

    final begin
        if (commit_fd != 0)
            $fclose(commit_fd);

        if (print_stats) begin
            $display("TB FINAL cycle=%0d last_sseg=0x%08x signed=%0d last_leds=0x%08x retired=%0d",
                     cycle_count, last_sseg, $signed(last_sseg), last_leds, dut.OTTER_CSR_FILE.counters[2]);
`ifdef OTTER_XMEM
            $display("TB XMEM reads=%0d writes=%0d cache_clears=%0d", xmem_reads, xmem_writes, xmem_invals);
`endif
            $display("TB IO wait_cycles=%0d squashed_read_hold_cycles=%0d", io_wait_cycles, io_squashed_hold_cycles);
            $display("TB STATS flushes=%0d mispredicts=%0d ic_fetch=%0d ic_fill=%0d ic_prefetch=%0d dc_hit=%0d dc_miss=%0d l2_hit=%0d l2=%0d",
                     flush_count, mispredict_count, fetch_count, dut.OTTER_CSR_FILE.counters[5],
                     dut.OTTER_CSR_FILE.counters[7], dcache_hit_count, l2_hit_count + l2_miss_count, l2_hit_count,
                     otter_defs_pkg::L2_ENABLE);
            $display("TB LSU sb_enq=%0d sb_fwd=%0d sb_drain=%0d sb_full_stall=%0d sb_conflict_stall=%0d fence_wait=%0d sq_fwd=%0d",
                     storebuf_enqueue_count, storebuf_forward_count, storebuf_drain_count,
                     storebuf_full_cycles, storebuf_conflict_cycles, fence_wait_cycles, sq_forward_count);
            $display("TB ATOM commits=%0d writes=%0d sc_success=%0d sc_fail=%0d res_set=%0d res_clear=%0d",
                     atomic_commit_count, atomic_write_count, atomic_sc_success_count,
                     atomic_sc_fail_count, reservation_set_count, reservation_clear_count);
            $display("TB REC recoveries=%0d store_squash=%0d load_squash=%0d memq_squash=%0d rs_squash=%0d fp_squash=%0d fdiv_kill=%0d nested=%0d",
                     mispredict_count, rec_store_squash, rec_load_squash, rec_memq_squash, rec_rs_squash,
                     rec_fp_squash, rec_fdiv_kill, rec_nested);
            $display("TB STALL recover=%0d serial=%0d intr=%0d rob=%0d rs_alu=%0d rs_br=%0d rs_mem=%0d rs_fp=%0d other=%0d fe_empty=%0d slot1_empty=%0d slot1_blocked=%0d",
                     st_recover, st_serial, st_intr, st_rob, st_rs_alu, st_rs_br, st_rs_mem, st_rs_fp, st_other,
                     fe_empty_cycles, slot1_empty_cycles, slot1_blocked_cycles);
            $display("TB OOO dual_dispatch=%0d dual_commit=%0d dispatch_stall=%0d rob_full=%0d lsu_busy=%0d cdb_conflict=%0d traps=%0d mrets=%0d",
                     dual_dispatch_count, dual_commit_count, dut.OTTER_CSR_FILE.counters[4], rob_full_cycles,
                     lsu_busy_cycles, cdb_conflict_cycles, trap_count, mret_count);
        end else begin : report
            longint cycles, retired;
            cycles = dut.OTTER_CSR_FILE.counters[0];
            retired = dut.OTTER_CSR_FILE.counters[2];

            $display("");
            $display("================ OTTER RV32IMAC out-of-order run report ================");
            if (run_status == "PASS")
                $display("Result        PASS (pass code %0d at cycle %0d)", pass_sseg, cycle_count);
            else
                $display("Result        %s (last SSEG value %0d at cycle %0d)", run_status, $signed(last_sseg), cycle_count);
            $display("Core          %0d cycles, %0d instructions retired, IPC %0.3f (CPI %0.3f)",
                     cycles, retired, (cycles == 0) ? 0.0 : real'(retired) / cycles,
                     (retired == 0) ? 0.0 : real'(cycles) / retired);
            $display("Dispatch      %0d two-wide dispatches, %0d stall cycles (ROB full %0d)",
                     dual_dispatch_count, dut.OTTER_CSR_FILE.counters[4], rob_full_cycles);
            $display("Stall causes  slot 0: recover %0d, serialize %0d, interrupt %0d, ROB %0d, ALU RS %0d, branch RS %0d, mem queue %0d, FP RS %0d, other %0d",
                     st_recover, st_serial, st_intr, st_rob, st_rs_alu, st_rs_br, st_rs_mem, st_rs_fp, st_other);
            $display("Front end     %0d cycles with no instruction to dispatch; slot 1 lost: %0d empty, %0d blocked",
                     fe_empty_cycles, slot1_empty_cycles, slot1_blocked_cycles);
            $display("Commit        %0d two-wide commits (%0.1f%% of retired instructions)",
                     dual_commit_count, percent(2 * dual_commit_count, retired));
            $display("Branches      %0d control-flow instructions, %0d mispredicted (%0.1f%% predicted correctly)",
                     branch_unit_count, mispredict_count, 100.0 - percent(mispredict_count, branch_unit_count));
            $display("Mispredicts   branch predicted not-taken %0d, predicted taken %0d; jal %0d; return %0d; other jalr %0d",
                     mp_br_nt, mp_br_t, mp_jal, mp_ret, mp_jalr);
            $display("CDB           %0d cycles with more finished results than free CDBs", cdb_conflict_cycles);
            $display("I-cache       %0d fetches, %0d line fills (%0.1f%% hit), %0d next-line prefetch hits",
                     fetch_count, dut.OTTER_CSR_FILE.counters[5],
                     100.0 - percent(dut.OTTER_CSR_FILE.counters[5], fetch_count), dut.OTTER_CSR_FILE.counters[7]);
            $display("D-cache       %0d loads, %0d misses (%0.1f%% hit); misses served by L2: %0d, by memory: %0d",
                     load_count, l2_hit_count + l2_miss_count, 100.0 - percent(l2_hit_count + l2_miss_count, load_count),
                     l2_hit_count, l2_miss_count);
            $display("Store buffer  %0d stores, %0d forwarded to loads, %0d overlap stalls, %0d full stalls",
                     storebuf_enqueue_count, storebuf_forward_count, storebuf_conflict_cycles, storebuf_full_cycles);
            $display("Atomics       %0d executed, SC %0d succeeded / %0d failed",
                     atomic_commit_count, atomic_sc_success_count, atomic_sc_fail_count);
            $display("Traps         %0d exceptions, %0d interrupts, %0d mret", trap_count, interrupt_count, mret_count);
            $display("=========================================================================");
        end
    end
endmodule
