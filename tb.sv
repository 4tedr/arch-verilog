`timescale 1ns/1ps
`include "defines.svh"
`include "cache_bplru.sv"
`include "cache_lru.sv"

module CacheTb;
  localparam int M = 64, N = 60, K = 32;
  localparam int BASE_A = 32'h128;
  localparam int BASE_B = BASE_A + M * K * 1;
  localparam int BASE_C = BASE_B + K * N * 2;

  logic clk = 0;
  always #5 clk = ~clk;
  logic rst;

  wire [`ADDR1_BUS_LEN-1:0] addr1_bp;
  wire [`CTR1_BUS_LEN-1:0]  cmd1_bp;
  wire [`DATA1_BUS_LEN-1:0] data1_bp;
  wire [`ADDR2_BUS_LEN-1:0] addr2_bp;
  wire [`CTR2_BUS_LEN-1:0]  cmd2_bp;
  wire [`DATA2_BUS_LEN-1:0] data2_bp;
  logic [63:0] hits_bp, accesses_bp;

  wire [`ADDR1_BUS_LEN-1:0] addr1_lr;
  wire [`CTR1_BUS_LEN-1:0]  cmd1_lr;
  wire [`DATA1_BUS_LEN-1:0] data1_lr;
  wire [`ADDR2_BUS_LEN-1:0] addr2_lr;
  wire [`CTR2_BUS_LEN-1:0]  cmd2_lr;
  wire [`DATA2_BUS_LEN-1:0] data2_lr;
  logic [63:0] hits_lr, accesses_lr;

  logic [`ADDR1_BUS_LEN-1:0] cpu_addr1_bp, cpu_addr1_lr;
  logic [`CTR1_BUS_LEN-1:0]  cpu_cmd1_bp,  cpu_cmd1_lr;
  logic [`DATA1_BUS_LEN-1:0] cpu_data1_bp, cpu_data1_lr;
  logic                      cpu_bus1_oe_bp, cpu_bus1_oe_lr;

  assign addr1_bp = cpu_bus1_oe_bp ? cpu_addr1_bp : 'z;
  assign cmd1_bp  = cpu_bus1_oe_bp ? cpu_cmd1_bp  : 'z;
  assign data1_bp = cpu_bus1_oe_bp ? cpu_data1_bp : 'z;

  assign addr1_lr = cpu_bus1_oe_lr ? cpu_addr1_lr : 'z;
  assign cmd1_lr  = cpu_bus1_oe_lr ? cpu_cmd1_lr  : 'z;
  assign data1_lr = cpu_bus1_oe_lr ? cpu_data1_lr : 'z;

  CacheBplru cache_bp (
    .clk(clk), .rst(rst),
    .addr1(addr1_bp), .cmd1(cmd1_bp), .data1(data1_bp),
    .addr2(addr2_bp), .cmd2(cmd2_bp), .data2(data2_bp),
    .hits(hits_bp), .accesses(accesses_bp)
  );

  CacheLru cache_lr (
    .clk(clk), .rst(rst),
    .addr1(addr1_lr), .cmd1(cmd1_lr), .data1(data1_lr),
    .addr2(addr2_lr), .cmd2(cmd2_lr), .data2(data2_lr),
    .hits(hits_lr), .accesses(accesses_lr)
  );

  typedef enum logic [3:0] {
    M_IDLE,
    M_LAT1, M_LAT2,
    M_READ_TX,
    M_WRITE_RX,
    M_WLAT1, M_WLAT2,
    M_WRITE_ACK
  } MemStateT;

  logic [15:0] ram_bp [0:65535];
  MemStateT    mem_st_bp;
  integer      mem_cnt_bp;
  logic [10:0] mem_line_bp;

  logic [`CTR2_BUS_LEN-1:0]  mem_cmd2_drv_bp;
  logic [`DATA2_BUS_LEN-1:0] mem_data2_drv_bp;
  logic                      mem_bus2_oe_bp;

  assign cmd2_bp  = mem_bus2_oe_bp ? mem_cmd2_drv_bp  : 'z;
  assign data2_bp = mem_bus2_oe_bp ? mem_data2_drv_bp : 'z;

  initial for (int i = 0; i < 65536; i++) ram_bp[i] = '0;

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      mem_st_bp <= M_IDLE;
      mem_cnt_bp <= 0; mem_line_bp <= '0;
    end else begin
      case (mem_st_bp)
        M_IDLE: begin
          if (cmd2_bp == `C2_READ) begin
            mem_line_bp <= addr2_bp;
            mem_st_bp   <= M_LAT2;
          end else if (cmd2_bp == `C2_WRITE) begin
            mem_line_bp <= addr2_bp;
            ram_bp[(addr2_bp << 5) + 0] <= data2_bp;
            mem_cnt_bp <= 1;
            mem_st_bp  <= M_WRITE_RX;
          end
        end
        M_LAT1: mem_st_bp <= M_LAT2;
        M_LAT2: begin mem_st_bp <= M_READ_TX; mem_cnt_bp <= 0; end
        M_READ_TX: begin
          if (mem_cnt_bp == 31) begin mem_st_bp <= M_IDLE;
            mem_cnt_bp <= 0; end
          else                      mem_cnt_bp <= mem_cnt_bp + 1;
        end
        M_WRITE_RX: begin
          ram_bp[(mem_line_bp << 5) + mem_cnt_bp] <= data2_bp;
          if (mem_cnt_bp == 31) begin mem_st_bp <= M_WLAT2; mem_cnt_bp <= 0;
          end
          else                      mem_cnt_bp <= mem_cnt_bp + 1;
        end
        M_WLAT1: mem_st_bp <= M_WLAT2;
        M_WLAT2: mem_st_bp <= M_WRITE_ACK;
        M_WRITE_ACK: mem_st_bp <= M_IDLE;
      endcase
    end
  end

  always_comb begin
    mem_bus2_oe_bp   = 1'b0;
    mem_cmd2_drv_bp  = `C2_NOP;
    mem_data2_drv_bp = '0;
    if (mem_st_bp == M_READ_TX) begin
      mem_bus2_oe_bp   = 1'b1;
      mem_cmd2_drv_bp  = `C2_RESPONSE;
      mem_data2_drv_bp = ram_bp[(mem_line_bp << 5) + mem_cnt_bp];
    end else if (mem_st_bp == M_WRITE_ACK) begin
      mem_bus2_oe_bp   = 1'b1;
      mem_cmd2_drv_bp  = `C2_RESPONSE;
    end
  end

  logic [15:0] ram_lr [0:65535];
  MemStateT    mem_st_lr;
  integer      mem_cnt_lr;
  logic [10:0] mem_line_lr;
  logic [`CTR2_BUS_LEN-1:0]  mem_cmd2_drv_lr;
  logic [`DATA2_BUS_LEN-1:0] mem_data2_drv_lr;

  logic                      mem_bus2_oe_lr;

  assign cmd2_lr  = mem_bus2_oe_lr ? mem_cmd2_drv_lr  : 'z;
  assign data2_lr = mem_bus2_oe_lr ? mem_data2_drv_lr : 'z;

  initial for (int i = 0; i < 65536; i++) ram_lr[i] = '0;

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      mem_st_lr <= M_IDLE;
      mem_cnt_lr <= 0; mem_line_lr <= '0;
    end else begin
      case (mem_st_lr)
        M_IDLE: begin
          if (cmd2_lr == `C2_READ) begin
            mem_line_lr <= addr2_lr;
            mem_st_lr   <= M_LAT2; 
          end else if (cmd2_lr == `C2_WRITE) begin
            mem_line_lr <= addr2_lr;
            ram_lr[(addr2_lr << 5) + 0] <= data2_lr;
            mem_cnt_lr <= 1;
            mem_st_lr  <= M_WRITE_RX;
          end
        end
        M_LAT1: mem_st_lr <= M_LAT2;
        M_LAT2: begin mem_st_lr <= M_READ_TX; mem_cnt_lr <= 0; end
        M_READ_TX: begin
          if (mem_cnt_lr == 31) begin mem_st_lr <= M_IDLE;
            mem_cnt_lr <= 0; end
          else                      mem_cnt_lr <= mem_cnt_lr + 1;
        end
        M_WRITE_RX: begin
          ram_lr[(mem_line_lr << 5) + mem_cnt_lr] <= data2_lr;
          if (mem_cnt_lr == 31) begin mem_st_lr <= M_WLAT2; mem_cnt_lr <= 0; 
          end
          else                      mem_cnt_lr <= mem_cnt_lr + 1;
        end
        M_WLAT1: mem_st_lr <= M_WLAT2;
        M_WLAT2: mem_st_lr <= M_WRITE_ACK;
        M_WRITE_ACK: mem_st_lr <= M_IDLE;
      endcase
    end
  end

  always_comb begin
    mem_bus2_oe_lr   = 1'b0;
    mem_cmd2_drv_lr  = `C2_NOP;
    mem_data2_drv_lr = '0;
    if (mem_st_lr == M_READ_TX) begin
      mem_bus2_oe_lr   = 1'b1;
      mem_cmd2_drv_lr  = `C2_RESPONSE;
      mem_data2_drv_lr = ram_lr[(mem_line_lr << 5) + mem_cnt_lr];
    end else if (mem_st_lr == M_WRITE_ACK) begin
      mem_bus2_oe_lr   = 1'b1;
      mem_cmd2_drv_lr  = `C2_RESPONSE;
    end
  end

  task automatic do_request_bp(input logic [`CTR1_BUS_LEN-1:0] cmd,
                               input logic [`ADDRESS_LEN-1:0]  addr,
                               input logic [31:0]              data);
    bit is_write_32 = (cmd == `C1_WRITE_32);
    cpu_addr1_bp  <= addr[`ADDRESS_LEN-1 : `OFFSET_LEN];
    cpu_cmd1_bp   <= cmd;
    cpu_data1_bp  <= data[15:0];
    cpu_bus1_oe_bp <= 1'b1;
    @(posedge clk);
    cpu_addr1_bp <= {{(`ADDR1_BUS_LEN-`OFFSET_LEN){1'b0}}, addr[`OFFSET_LEN-1:0]};
    if (is_write_32) cpu_data1_bp <= data[31:16];
    @(posedge clk);
    cpu_bus1_oe_bp <= 1'b0;
    @(posedge clk);
    while (cmd1_bp === 3'bzzz) @(posedge clk);
    if (cmd == `C1_READ_32) @(posedge clk);
    @(posedge clk);
    cpu_cmd1_bp   <= `C1_NOP;
    cpu_bus1_oe_bp <= 1'b1;
    @(posedge clk);
  endtask

  task automatic do_request_lr(input logic [`CTR1_BUS_LEN-1:0] cmd,
                               input logic [`ADDRESS_LEN-1:0]  addr,
                               input logic [31:0]              data);
    bit is_write_32 = (cmd == `C1_WRITE_32);
    cpu_addr1_lr  <= addr[`ADDRESS_LEN-1 : `OFFSET_LEN];
    cpu_cmd1_lr   <= cmd;
    cpu_data1_lr  <= data[15:0];
    cpu_bus1_oe_lr <= 1'b1;
    @(posedge clk);
    cpu_addr1_lr <= {{(`ADDR1_BUS_LEN-`OFFSET_LEN){1'b0}}, addr[`OFFSET_LEN-1:0]};
    if (is_write_32) cpu_data1_lr <= data[31:16];
    @(posedge clk);
    cpu_bus1_oe_lr <= 1'b0;
    @(posedge clk);
    while (cmd1_lr === 3'bzzz) @(posedge clk);
    if (cmd == `C1_READ_32) @(posedge clk);
    @(posedge clk);
    cpu_cmd1_lr   <= `C1_NOP;
    cpu_bus1_oe_lr <= 1'b1;
    @(posedge clk);
  endtask

  initial begin
    rst = 1;
    cpu_cmd1_bp   = `C1_NOP; cpu_cmd1_lr   = `C1_NOP;
    cpu_addr1_bp  = '0;      cpu_addr1_lr  = '0;
    cpu_data1_bp  = '0;      cpu_data1_lr  = '0;
    cpu_bus1_oe_bp = 1'b1;    cpu_bus1_oe_lr = 1'b1;
    repeat(5) @(posedge clk);
    rst = 0;
    repeat(2) @(posedge clk);
    fork
      begin : drv_bp
        for (int y = 0; y < M; y++) begin
          for (int x = 0; x < N; x++) begin
            for (int k = 0; k < K; k++) begin
              do_request_bp(`C1_READ_8,  BASE_A + y*K + k,        32'd0);
              do_request_bp(`C1_READ_16, BASE_B + (k*N + x)*2,    32'd0);
            end
            do_request_bp(`C1_WRITE_32, BASE_C + (y*N + x)*4, 32'h0);
          end
        end
      end
      begin : drv_lr
        for (int y = 0; y < M; y++) begin
          for (int x = 0; x < N; x++) begin
            for (int k = 0; k < K; k++) begin
              do_request_lr(`C1_READ_8,  BASE_A + y*K + k,  32'd0);
              do_request_lr(`C1_READ_16, BASE_B + (k*N + x)*2,    32'd0);
            end
            do_request_lr(`C1_WRITE_32, BASE_C + (y*N + x)*4, 32'h0);
          end
        end
      end
    join
    repeat(10) @(posedge clk);

    $display("| replacement |  hitrate  |    hits    |  accesses  |");
    $display("| :---------- | --------: | ---------: | ----------: |");
    if (accesses_lr == 0)
      $display("| LRU         |       nan%% | %10d | %10d |", hits_lr, accesses_lr);
    else
      $display("| LRU         |  %3.4f%% | %10d | %10d |",
               real'(hits_lr) / real'(accesses_lr) * 100.0, hits_lr, accesses_lr);
    if (accesses_bp == 0)
      $display("| bpLRU       |       nan%% | %10d | %10d |", hits_bp, accesses_bp);
    else
      $display("| bpLRU       |  %3.4f%% | %10d | %10d |",
               real'(hits_bp) / real'(accesses_bp) * 100.0, hits_bp, accesses_bp);
    $finish(0);
  end
endmodule