// File: tb/tb_axi_slave.sv
// Purpose: Self-checking AXI4-Lite Slave testbench
//          Strictly compatible with Windows Icarus Verilog (iverilog -g2012)
//
// Features:
//   - Golden reference model scoreboard (4x32-bit expected register array)
//   - 5 structured test scenarios (Happy path, B2B, Stall/Hold, Errors, Watchdog)
//   - Summary metrics log + axi_slave.vcd dump for GTKWave
//
// Note for future UVM/SVA upgrade (on EDA Playground / commercial tools):
//   - Replace plain tasks with uvm_driver / uvm_monitor / uvm_scoreboard
//   - Connect axi4_lite_if using virtual interface + clocking blocks + modports
//   - Replace procedural hold checks with concurrent SVA assertions (|=> $stable)

`timescale 1ns/1ps

module tb_axi_slave;

    localparam int ADDR_WIDTH = 32;
    localparam int DATA_WIDTH = 32;
    localparam int NUM_REGS   = 4;

    localparam logic [1:0] RESP_OKAY   = 2'b00;
    localparam logic [1:0] RESP_SLVERR = 2'b10;
    localparam logic [1:0] RESP_DECERR = 2'b11;

    // 1. Clock generator (10 ns period = 100 MHz)
    logic aclk = 1'b0;
    always #5 aclk = ~aclk;

    // 2. Interface bundle (all 5 AXI4-Lite channels)
    axi4_lite_if #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) axi_if (.aclk(aclk));

    // 3. Instantiate DUT (Device Under Test)
    axi4_lite_slave #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .NUM_REGS  (NUM_REGS)
    ) dut (
        .aclk          (aclk),
        .aresetn       (axi_if.aresetn),
        .s_axi_awaddr  (axi_if.awaddr),
        .s_axi_awvalid (axi_if.awvalid),
        .s_axi_awready (axi_if.awready),
        .s_axi_wdata   (axi_if.wdata),
        .s_axi_wstrb   (axi_if.wstrb),
        .s_axi_wvalid  (axi_if.wvalid),
        .s_axi_wready  (axi_if.wready),
        .s_axi_bresp   (axi_if.bresp),
        .s_axi_bvalid  (axi_if.bvalid),
        .s_axi_bready  (axi_if.bready),
        .s_axi_araddr  (axi_if.araddr),
        .s_axi_arvalid (axi_if.arvalid),
        .s_axi_arready (axi_if.arready),
        .s_axi_rdata   (axi_if.rdata),
        .s_axi_rresp   (axi_if.rresp),
        .s_axi_rvalid  (axi_if.rvalid),
        .s_axi_rready  (axi_if.rready)
    );

    // =========================================================================
    // Golden Reference Model (Scoreboard) + Summary Metrics
    // =========================================================================
    logic [DATA_WIDTH-1:0] expected_mem [0:NUM_REGS-1];

    int total_writes          = 0;
    int total_reads           = 0;
    int error_resps           = 0;
    int stall_cycles          = 0;
    int scoreboard_mismatches = 0;

    // Reset helper: sets all Master outputs cleanly to 0
    task automatic apply_reset();
        int idx;
        axi_if.aresetn = 1'b0;
        axi_if.awaddr  = 32'd0;
        axi_if.awvalid = 1'b0;
        axi_if.wdata   = 32'd0;
        axi_if.wstrb   = 4'b0000;
        axi_if.wvalid  = 1'b0;
        axi_if.bready  = 1'b0;
        axi_if.araddr  = 32'd0;
        axi_if.arvalid = 1'b0;
        axi_if.rready  = 1'b0;
        for (idx = 0; idx < NUM_REGS; idx = idx + 1) begin
            expected_mem[idx] = 32'd0;
        end
        repeat (3) @(negedge aclk);
        axi_if.aresetn = 1'b1;
        @(negedge aclk);
    endtask

    // Scoreboard check helper
    task automatic check_eq(
        input logic  ok,
        input string label
    );
        if (ok) begin
            $display("  [PASS] %s", label);
        end else begin
            $display("  [FAIL] %s", label);
            scoreboard_mismatches = scoreboard_mismatches + 1;
        end
    endtask

    // Helper: AXI4-Lite Write (supports stall_b_cycles & staggered AW/W)
    task automatic axi_write(
        input  logic [31:0] addr,
        input  logic [31:0] data,
        input  logic [3:0]  strb,
        input  int          stall_b_cycles,
        input  bit          stagger_w,
        input  logic [1:0]  exp_resp,
        input  string       tag
    );
        logic [1:0] held_bresp;
        bit         aw_done;
        bit         w_done;
        int         c;

        // Drive AW (and W immediately unless staggered)
        @(negedge aclk);
        axi_if.awaddr  = addr;
        axi_if.awvalid = 1'b1;
        axi_if.bready  = (stall_b_cycles == 0) ? 1'b1 : 1'b0;

        if (!stagger_w) begin
            axi_if.wdata  = data;
            axi_if.wstrb  = strb;
            axi_if.wvalid = 1'b1;
        end

        aw_done = 1'b0;
        w_done  = 1'b0;

        // Wait for AW and W handshakes
        while (!(aw_done && w_done)) begin
            @(posedge aclk);
            if (axi_if.awvalid && axi_if.awready) aw_done = 1'b1;
            if (axi_if.wvalid  && axi_if.wready)  w_done  = 1'b1;

            @(negedge aclk);
            if (aw_done) axi_if.awvalid = 1'b0;
            if (w_done)  axi_if.wvalid  = 1'b0;
            // For staggered test, launch W 1 cycle after AW
            if (stagger_w && aw_done && !w_done && !axi_if.wvalid) begin
                axi_if.wdata  = data;
                axi_if.wstrb  = strb;
                axi_if.wvalid = 1'b1;
            end
        end

        // Wait until BVALID goes high
        while (!axi_if.bvalid) begin
            @(posedge aclk);
            #1;
        end

        // Scenario 3 check: if stalled, BVALID and BRESP MUST hold stable
        if (stall_b_cycles > 0) begin
            held_bresp = axi_if.bresp;
            for (c = 0; c < stall_b_cycles; c = c + 1) begin
                @(posedge aclk);
                #1;
                stall_cycles = stall_cycles + 1;
                if (!axi_if.bvalid || (axi_if.bresp !== held_bresp)) begin
                    $display("  [FAIL] %s: B-channel violated stability during BREADY=0 stall!", tag);
                    scoreboard_mismatches = scoreboard_mismatches + 1;
                end
            end
            @(negedge aclk);
            axi_if.bready = 1'b1;
        end

        // Complete B handshake
        @(posedge aclk);
        total_writes = total_writes + 1;
        if (axi_if.bresp !== RESP_OKAY) error_resps = error_resps + 1;

        check_eq(axi_if.bresp === exp_resp,
                 $sformatf("%s | WR addr=0x%08h data=0x%08h strb=%b bresp=%b",
                           tag, addr, data, strb, axi_if.bresp));

        // Update golden model if write was OKAY
        if (exp_resp == RESP_OKAY && axi_if.bresp == RESP_OKAY) begin
            if (strb[0]) expected_mem[addr[3:2]][7:0]   = data[7:0];
            if (strb[1]) expected_mem[addr[3:2]][15:8]  = data[15:8];
            if (strb[2]) expected_mem[addr[3:2]][23:16] = data[23:16];
            if (strb[3]) expected_mem[addr[3:2]][31:24] = data[31:24];
        end

        @(negedge aclk);
        axi_if.bready = 1'b0;
    endtask

    // Helper: AXI4-Lite Read (supports stall_r_cycles)
    task automatic axi_read(
        input  logic [31:0] addr,
        input  int          stall_r_cycles,
        input  logic [1:0]  exp_resp,
        input  logic [31:0] exp_data,
        input  string       tag
    );
        logic [1:0]  held_rresp;
        logic [31:0] held_rdata;
        int          c;

        // Drive AR
        @(negedge aclk);
        axi_if.araddr  = addr;
        axi_if.arvalid = 1'b1;
        axi_if.rready  = (stall_r_cycles == 0) ? 1'b1 : 1'b0;

        // Wait for AR handshake
        @(posedge aclk);
        while (!(axi_if.arvalid && axi_if.arready)) begin
            @(posedge aclk);
        end
        @(negedge aclk);
        axi_if.arvalid = 1'b0;

        // Wait until RVALID goes high
        while (!axi_if.rvalid) begin
            @(posedge aclk);
            #1;
        end

        // Scenario 3 check: if stalled, RVALID, RDATA, RRESP MUST hold stable
        if (stall_r_cycles > 0) begin
            held_rresp = axi_if.rresp;
            held_rdata = axi_if.rdata;
            for (c = 0; c < stall_r_cycles; c = c + 1) begin
                @(posedge aclk);
                #1;
                stall_cycles = stall_cycles + 1;
                if (!axi_if.rvalid || (axi_if.rresp !== held_rresp) || (axi_if.rdata !== held_rdata)) begin
                    $display("  [FAIL] %s: R-channel violated stability during RREADY=0 stall!", tag);
                    scoreboard_mismatches = scoreboard_mismatches + 1;
                end
            end
            @(negedge aclk);
            axi_if.rready = 1'b1;
        end

        // Complete R handshake
        @(posedge aclk);
        total_reads = total_reads + 1;
        if (axi_if.rresp !== RESP_OKAY) error_resps = error_resps + 1;

        check_eq((axi_if.rresp === exp_resp) && (axi_if.rdata === exp_data),
                 $sformatf("%s | RD addr=0x%08h rdata=0x%08h (exp=0x%08h) rresp=%b",
                           tag, addr, axi_if.rdata, exp_data, axi_if.rresp));

        @(negedge aclk);
        axi_if.rready = 1'b0;
    endtask

    // =========================================================================
    // Main Verification Flow with Scenario 5: Timeout Watchdog
    // =========================================================================
    initial begin
        $dumpfile("axi_slave.vcd");
        $dumpvars(0, tb_axi_slave);

        $display("============================================================");
        $display("  AXI4-Lite Slave Verification (SystemVerilog)");
        $display("============================================================");

        apply_reset();

        // Scenario 5: Watchdog using fork...join_any + disable fork
        // Stops simulation with an error if any handshake hangs past 200 cycles
        fork
            begin : main_test_thread
                // ---- Scenario 1: Basic Write & Read (Happy Path + Byte Strobe) ----
                $display("\n--- Scenario 1: Basic Write & Read (Happy Path + Byte Strobe) ---");
                axi_write(32'h0000_0000, 32'h1234_5678, 4'b1111, 0, 1'b0, RESP_OKAY, "S1-FullWR");
                axi_read (32'h0000_0000, 0, RESP_OKAY, expected_mem[0], "S1-FullRD");
                axi_write(32'h0000_0000, 32'h0000_00AA, 4'b0001, 0, 1'b0, RESP_OKAY, "S1-ByteStrbWR");
                axi_read (32'h0000_0000, 0, RESP_OKAY, 32'h1234_56AA, "S1-ByteStrbRD");

                // ---- Scenario 2: Back-to-Back Transfers + Staggered AW/W ----
                $display("\n--- Scenario 2: Back-to-Back Transfers & Staggered AW/W ---");
                axi_write(32'h0000_0000, 32'hCAFE_0000, 4'b1111, 0, 1'b0, RESP_OKAY, "S2-B2B-W0");
                axi_write(32'h0000_0004, 32'hCAFE_0004, 4'b1111, 0, 1'b1, RESP_OKAY, "S2-Stag-W1");
                axi_write(32'h0000_0008, 32'hCAFE_0008, 4'b1111, 0, 1'b0, RESP_OKAY, "S2-B2B-W2");
                axi_write(32'h0000_000C, 32'hCAFE_000C, 4'b1111, 0, 1'b1, RESP_OKAY, "S2-Stag-W3");

                axi_read(32'h0000_0000, 0, RESP_OKAY, expected_mem[0], "S2-B2B-R0");
                axi_read(32'h0000_0004, 0, RESP_OKAY, expected_mem[1], "S2-B2B-R1");
                axi_read(32'h0000_0008, 0, RESP_OKAY, expected_mem[2], "S2-B2B-R2");
                axi_read(32'h0000_000C, 0, RESP_OKAY, expected_mem[3], "S2-B2B-R3");

                // ---- Scenario 3: Ready/Valid Stall & Hold Check ----
                $display("\n--- Scenario 3: Ready/Valid Stall & Hold Check ---");
                axi_write(32'h0000_0004, 32'hBEEF_4444, 4'b1111, 3, 1'b0, RESP_OKAY, "S3-StallB");
                axi_read (32'h0000_0004, 3, RESP_OKAY, 32'hBEEF_4444, "S3-StallR");

                // ---- Scenario 4: Invalid-Address Error Responses (SLVERR & DECERR) ----
                $display("\n--- Scenario 4: Invalid-Address Errors (SLVERR & DECERR) ---");
                axi_write(32'h0000_0002, 32'hDEAD_0001, 4'b1111, 0, 1'b0, RESP_SLVERR, "S4-MisalignWR");
                axi_read (32'h0000_0002, 0, RESP_SLVERR, 32'hDEAD_BEEF, "S4-MisalignRD");
                axi_write(32'h0000_0010, 32'hDEAD_0002, 4'b1111, 0, 1'b0, RESP_DECERR, "S4-OOR-WR");
                axi_read (32'h0000_0010, 0, RESP_DECERR, 32'hDEAD_BEEF, "S4-OOR-RD");

                repeat (2) @(negedge aclk);
            end

            begin : watchdog_thread
                repeat (200) @(posedge aclk);
                $display("\n[TIMEOUT] WATCHDOG TRIGGERED: Simulation exceeded 200 cycles!");
                scoreboard_mismatches = scoreboard_mismatches + 1;
            end
        join_any
        disable fork;

        // =====================================================================
        // Summary Log
        // =====================================================================
        $display("\n============================================================");
        $display("  SUMMARY REPORT");
        $display("============================================================");
        $display("  TOTAL_WRITES          = %0d", total_writes);
        $display("  TOTAL_READS           = %0d", total_reads);
        $display("  ERROR_RESPS           = %0d", error_resps);
        $display("  STALL_CYCLES          = %0d", stall_cycles);
        $display("  SCOREBOARD_MISMATCHES = %0d", scoreboard_mismatches);
        if (scoreboard_mismatches == 0) begin
            $display("  STATUS                = PASS");
        end else begin
            $display("  STATUS                = FAIL");
        end
        $display("============================================================");

        $finish;
    end

endmodule
