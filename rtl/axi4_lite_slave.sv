// File: rtl/axi4_lite_slave.sv
// Purpose: AXI4-Lite Slave DUT (iverilog -g2012 compatible)
//          5 independent channels (AW, W, B, AR, R)
//          4 x 32-bit register bank (addresses 0x00, 0x04, 0x08, 0x0C)
//          Byte strobes (wstrb) + OKAY / SLVERR / DECERR error responses

module axi4_lite_slave #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32,
    parameter NUM_REGS   = 4
)(
    input  logic                    aclk,     // Heartbeat clock
    input  logic                    aresetn,  // Active-low reset (0 = reset, 1 = run)

    // 1. AW Channel (Write Address: Master -> Slave)
    input  logic [ADDR_WIDTH-1:0]   s_axi_awaddr,
    input  logic                    s_axi_awvalid,
    output logic                    s_axi_awready,

    // 2. W Channel (Write Data + Byte Enable: Master -> Slave)
    input  logic [DATA_WIDTH-1:0]   s_axi_wdata,
    input  logic [DATA_WIDTH/8-1:0] s_axi_wstrb,
    input  logic                    s_axi_wvalid,
    output logic                    s_axi_wready,

    // 3. B Channel (Write Response receipt: Slave -> Master)
    output logic [1:0]              s_axi_bresp,
    output logic                    s_axi_bvalid,
    input  logic                    s_axi_bready,

    // 4. AR Channel (Read Address: Master -> Slave)
    input  logic [ADDR_WIDTH-1:0]   s_axi_araddr,
    input  logic                    s_axi_arvalid,
    output logic                    s_axi_arready,

    // 5. R Channel (Read Data + Response receipt: Slave -> Master)
    output logic [DATA_WIDTH-1:0]   s_axi_rdata,
    output logic [1:0]              s_axi_rresp,
    output logic                    s_axi_rvalid,
    input  logic                    s_axi_rready
);

    // AXI4-Lite 2-bit response codes (receipt slip codes)
    localparam [1:0] RESP_OKAY   = 2'b00; // Valid address & 4-byte aligned
    localparam [1:0] RESP_SLVERR = 2'b10; // Inside 0x00..0x0F, but misaligned (e.g. 0x02)
    localparam [1:0] RESP_DECERR = 2'b11; // Outside slave range (>= 0x10)

    // 4-drawer register cupboard: 0x00, 0x04, 0x08, 0x0C
    logic [DATA_WIDTH-1:0] reg_mem [0:NUM_REGS-1];

    // Hold registers in case AW and W arrive on different clock beats
    logic                    aw_captured;
    logic [ADDR_WIDTH-1:0]   awaddr_q;
    logic                    w_captured;
    logic [DATA_WIDTH-1:0]   wdata_q;
    logic [DATA_WIDTH/8-1:0] wstrb_q;

    integer i;

    // READY outputs (strict AXI rule: READY never depends on VALID)
    assign s_axi_awready = (!aw_captured) && (!s_axi_bvalid);
    assign s_axi_wready  = (!w_captured)  && (!s_axi_bvalid);
    assign s_axi_arready = !s_axi_rvalid;

    // Valid/Ready handshake signals (transfer happens ONLY when both are 1)
    wire aw_hs = s_axi_awvalid && s_axi_awready;
    wire w_hs  = s_axi_wvalid  && s_axi_wready;
    wire b_hs  = s_axi_bvalid  && s_axi_bready;
    wire ar_hs = s_axi_arvalid && s_axi_arready;
    wire r_hs  = s_axi_rvalid  && s_axi_rready;

    // Combine latched or newly arriving AW and W cleanly
    wire [ADDR_WIDTH-1:0]   wr_addr  = aw_captured ? awaddr_q : s_axi_awaddr;
    wire [DATA_WIDTH-1:0]   wr_data  = w_captured  ? wdata_q  : s_axi_wdata;
    wire [DATA_WIDTH/8-1:0] wr_strb  = w_captured  ? wstrb_q  : s_axi_wstrb;
    wire                    do_write = (!s_axi_bvalid) && (aw_captured || aw_hs) && (w_captured || w_hs);

    // =========================================================================
    // WRITE PATH: AW + W -> Register Bank Update -> B Response
    // =========================================================================
    always_ff @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            aw_captured  <= 1'b0;
            awaddr_q     <= {ADDR_WIDTH{1'b0}};
            w_captured   <= 1'b0;
            wdata_q      <= {DATA_WIDTH{1'b0}};
            wstrb_q      <= {(DATA_WIDTH/8){1'b0}};
            s_axi_bvalid <= 1'b0;
            s_axi_bresp  <= RESP_OKAY;
            for (i = 0; i < NUM_REGS; i = i + 1) begin
                reg_mem[i] <= {DATA_WIDTH{1'b0}};
            end
        end else begin
            // Save AW if W has not arrived yet
            if (aw_hs && !do_write) begin
                aw_captured <= 1'b1;
                awaddr_q    <= s_axi_awaddr;
            end

            // Save W if AW has not arrived yet
            if (w_hs && !do_write) begin
                w_captured <= 1'b1;
                wdata_q    <= s_axi_wdata;
                wstrb_q    <= s_axi_wstrb;
            end

            // Execute write once BOTH AW and W are ready, then raise BVALID
            if (do_write) begin
                aw_captured  <= 1'b0;
                w_captured   <= 1'b0;
                s_axi_bvalid <= 1'b1;

                if (wr_addr[ADDR_WIDTH-1:4] != {(ADDR_WIDTH-4){1'b0}}) begin
                    s_axi_bresp <= RESP_DECERR; // Out of range (>= 0x10)
                end else if (wr_addr[1:0] != 2'b00) begin
                    s_axi_bresp <= RESP_SLVERR; // Misaligned address inside range
                end else begin
                    s_axi_bresp <= RESP_OKAY;
                    if (wr_strb[0]) reg_mem[wr_addr[3:2]][7:0]   <= wr_data[7:0];
                    if (wr_strb[1]) reg_mem[wr_addr[3:2]][15:8]  <= wr_data[15:8];
                    if (wr_strb[2]) reg_mem[wr_addr[3:2]][23:16] <= wr_data[23:16];
                    if (wr_strb[3]) reg_mem[wr_addr[3:2]][31:24] <= wr_data[31:24];
                end
            end else if (b_hs) begin
                // Hold BVALID & BRESP stable until Master asserts BREADY
                s_axi_bvalid <= 1'b0;
                s_axi_bresp  <= RESP_OKAY;
            end
        end
    end

    // =========================================================================
    // READ PATH: AR -> Register Bank Lookup -> R Data + Response
    // =========================================================================
    always_ff @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            s_axi_rvalid <= 1'b0;
            s_axi_rresp  <= RESP_OKAY;
            s_axi_rdata  <= {DATA_WIDTH{1'b0}};
        end else begin
            if (ar_hs) begin
                s_axi_rvalid <= 1'b1;

                if (s_axi_araddr[ADDR_WIDTH-1:4] != {(ADDR_WIDTH-4){1'b0}}) begin
                    s_axi_rresp <= RESP_DECERR;   // Out of range (>= 0x10)
                    s_axi_rdata <= 32'hDEAD_BEEF; // Clear error marker on waveform
                end else if (s_axi_araddr[1:0] != 2'b00) begin
                    s_axi_rresp <= RESP_SLVERR;   // Misaligned address inside range
                    s_axi_rdata <= 32'hDEAD_BEEF;
                end else begin
                    s_axi_rresp <= RESP_OKAY;
                    s_axi_rdata <= reg_mem[s_axi_araddr[3:2]];
                end
            end else if (r_hs) begin
                // Hold RVALID, RDATA & RRESP stable until Master asserts RREADY
                s_axi_rvalid <= 1'b0;
                s_axi_rresp  <= RESP_OKAY;
                s_axi_rdata  <= {DATA_WIDTH{1'b0}};
            end
        end
    end

endmodule
