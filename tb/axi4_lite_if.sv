// File: tb/axi4_lite_if.sv
// Purpose: SystemVerilog interface bundling all 5 AXI4-Lite channels
// Project 1 analogy: Upgraded version of tb/bus_if.sv (1 channel -> 5 channels)

interface axi4_lite_if #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32
)(
    input logic aclk
);
    // Active-low reset (0 = reset, 1 = run)
    logic                    aresetn;

    // 1. AW Channel (Write Address: Master -> Slave)
    logic [ADDR_WIDTH-1:0]   awaddr;
    logic                    awvalid;
    logic                    awready;

    // 2. W Channel (Write Data + Byte Strobes: Master -> Slave)
    logic [DATA_WIDTH-1:0]   wdata;
    logic [DATA_WIDTH/8-1:0] wstrb;
    logic                    wvalid;
    logic                    wready;

    // 3. B Channel (Write Response: Slave -> Master)
    logic [1:0]              bresp;
    logic                    bvalid;
    logic                    bready;

    // 4. AR Channel (Read Address: Master -> Slave)
    logic [ADDR_WIDTH-1:0]   araddr;
    logic                    arvalid;
    logic                    arready;

    // 5. R Channel (Read Data + Response: Slave -> Master)
    logic [DATA_WIDTH-1:0]   rdata;
    logic [1:0]              rresp;
    logic                    rvalid;
    logic                    rready;
endinterface
