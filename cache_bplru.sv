`include "defines.svh"

module CacheBplru (
  input logic clk,
  input logic rst,

  inout wire [`ADDR1_BUS_LEN-1:0] addr1,
  inout wire [`CTR1_BUS_LEN-1:0] cmd1,
  inout wire [`DATA1_BUS_LEN-1:0] data1,

  inout wire [`ADDR2_BUS_LEN-1:0] addr2,
  inout wire [`CTR2_BUS_LEN-1:0] cmd2,
  inout wire [`DATA2_BUS_LEN-1:0] data2,

  output logic [63:0] hits,
  output logic [63:0] accesses
);

  localparam logic [4:0] BURST_MAX = (`CACHE_LINE_SIZE * 8 / `DATA2_BUS_LEN) - 1;
  localparam logic [31:0] ZERO_64 = 64'd0;
  localparam logic [31:0] INC_VAL = 64'd1;

  logic [`TAG_LEN-1:0] cache_tag [0:`CACHE_SET_COUNT-1][0:`CACHE_WAY-1];
  logic cache_valid [0:`CACHE_SET_COUNT-1][0:`CACHE_WAY-1];
  logic cache_dirty [0:`CACHE_SET_COUNT-1][0:`CACHE_WAY-1];
  logic [`CACHE_LINE_SIZE*8-1:0] cache_data [0:`CACHE_SET_COUNT-1][0:`CACHE_WAY-1];

  logic [`TAG_LEN-1:0] addr_tag;
  logic [`INDEX_LEN-1:0] addr_index;
  logic [`OFFSET_LEN-1:0] addr_offset;
  logic [`CTR1_BUS_LEN-1:0] cmd_reg;
  logic [31:0] data_reg;

  typedef enum logic [3:0] {
    IDLE,
    GET_OFFSET,
    COMPARE_TAG,
    WB_SEND,
    WB_WAIT,
    ALLOC_CMD,
    ALLOC_RECV,
    SEND_RESPONSE
  } StateT;

  StateT curr_state, next_state;

  logic [4:0] mem_count;
  logic resp_count;
  logic [`CACHE_WAY-1:0] mru_bits [0:`CACHE_SET_COUNT-1];
  
  logic [1:0] hit_way;
  logic hit;
  logic [1:0] victim_way;
  
  logic is_invalidate;
  logic [1:0] target_way;

  logic [`ADDR1_BUS_LEN-1:0] addr1_drv;
  logic [`CTR1_BUS_LEN-1:0] cmd1_drv;
  logic [`DATA1_BUS_LEN-1:0] data1_drv;
  logic bus1_oe;

  assign addr1 = bus1_oe ? addr1_drv : 'z;
  assign  cmd1 = bus1_oe ? cmd1_drv  : 'z;
  assign data1 = bus1_oe ? data1_drv : 'z;

  logic [`ADDR2_BUS_LEN-1:0] addr2_drv;
  logic [`CTR2_BUS_LEN-1:0] cmd2_drv;
  logic [`DATA2_BUS_LEN-1:0] data2_drv;
  logic bus2_oe;

  assign addr2 = bus2_oe ? addr2_drv : 'z;
  assign  cmd2 = bus2_oe ? cmd2_drv  : 'z;
  assign data2 = bus2_oe ? data2_drv : 'z;

  wire cmd1_is_valid = !$isunknown(cmd1) && (cmd1 !== `C1_NOP);
  wire cmd2_is_valid = (cmd2 === `C2_RESPONSE);

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      curr_state <= IDLE;
      mem_count <= 5'd0;
      resp_count <= 1'b0;
      is_invalidate <= 1'b0;
      target_way <= 2'b00;
      addr_tag <= '0;
      addr_index <= '0;
      addr_offset <= '0;
      cmd_reg <= `C1_NOP;
      data_reg <= 32'd0;
      hits <= ZERO_64;
      accesses <= ZERO_64;
      for (int i = 0; i < 16; ++i) begin
        mru_bits[i] <= 4'b0000;
        for (int j = 0; j < 4; ++j) begin
          cache_valid[i][j] <= 1'b0;
          cache_dirty[i][j] <= 1'b0;
        end
      end
    end else begin
      curr_state <= next_state;

      case (curr_state)
        IDLE: begin
          mem_count <= 5'd0;
          resp_count <= 1'b0;
          if (cmd1_is_valid) begin
            addr_tag <= addr1[`ADDR1_BUS_LEN-1 : `INDEX_LEN];
            addr_index <= addr1[`INDEX_LEN-1 : 0];
            cmd_reg <= cmd1;
            data_reg[15:0] <= data1;
            is_invalidate <= (cmd1 == `C1_INVALIDATE);
            if (cmd1 != `C1_INVALIDATE) accesses <= accesses + INC_VAL;
          end
        end

        GET_OFFSET: begin
          addr_offset <= addr1[`OFFSET_LEN-1 : 0];
          if (cmd_reg == `C1_WRITE_32) data_reg[31:16] <= data1;
          else data_reg[31:16] <= 16'd0;
        end

        COMPARE_TAG: begin
          if (hit) begin
            target_way <= hit_way;
            if (!is_invalidate) hits <= hits + INC_VAL;
            if (is_invalidate) begin
              if (!cache_dirty[addr_index][hit_way])
                cache_valid[addr_index][hit_way] <= 1'b0;
            end else begin
              if ((mru_bits[addr_index] | (4'b0001 << hit_way)) == 4'b1111)
                mru_bits[addr_index] <= (4'b0001 << hit_way);
              else
                mru_bits[addr_index] <= mru_bits[addr_index] | (4'b0001 << hit_way);
            end
          end else begin
            target_way <= victim_way;
          end
        end

        WB_SEND: begin
          if (mem_count == BURST_MAX) mem_count <= 5'd0;
          else mem_count <= mem_count + 5'd1;
        end

        WB_WAIT: begin
          if (cmd2_is_valid) begin
            if (is_invalidate) begin
              cache_valid[addr_index][target_way] <= 1'b0;
              cache_dirty[addr_index][target_way] <= 1'b0;
            end
          end
        end

        ALLOC_CMD: begin
        end

        ALLOC_RECV: begin
          if (cmd2_is_valid) begin
            cache_data[addr_index][target_way][mem_count * `DATA2_BUS_LEN +: `DATA2_BUS_LEN] <= data2;
            if (mem_count == BURST_MAX) begin
              cache_tag[addr_index][target_way] <= addr_tag;
              cache_valid[addr_index][target_way] <= 1'b1;
              cache_dirty[addr_index][target_way] <= 1'b0;
              mem_count <= 5'd0;
              if ((mru_bits[addr_index] | (4'b0001 << target_way)) == 4'b1111)
                mru_bits[addr_index] <= (4'b0001 << target_way);
              else
                mru_bits[addr_index] <= mru_bits[addr_index] | (4'b0001 << target_way);
            end else begin
              mem_count <= mem_count + 5'd1;
            end
          end
        end

        SEND_RESPONSE: begin
          if (resp_count == 1'b0 && !is_invalidate) begin
            case (cmd_reg)
              `C1_WRITE_8: begin
                cache_data[addr_index][target_way][addr_offset*8 +: 8] <= data_reg[7:0];
                cache_dirty[addr_index][target_way] <= 1'b1;
              end
              `C1_WRITE_16: begin
                cache_data[addr_index][target_way][addr_offset*8 +: 16] <= data_reg[15:0];
                cache_dirty[addr_index][target_way] <= 1'b1;
              end
              `C1_WRITE_32: begin
                cache_data[addr_index][target_way][addr_offset*8 +: 32] <= data_reg[31:0];
                cache_dirty[addr_index][target_way] <= 1'b1;
              end
              default: ;
            endcase
          end
          if (cmd_reg == `C1_READ_32 && resp_count == 1'b0)
            resp_count <= 1'b1;
          else
            resp_count <= 1'b0;
        end
      endcase
    end
  end

  logic [`CACHE_WAY-1:0] mru_cur;
  assign mru_cur = mru_bits[addr_index];

  always_comb begin
    logic [1:0] i;
    hit = 1'b0;
    hit_way = 2'b00;
    for (i = 2'd0; i < `CACHE_WAY-1; i = i + 2'd1) begin
      if (cache_valid[addr_index][i] && (cache_tag[addr_index][i] == addr_tag)) begin
        hit = 1'b1;
        hit_way = i;
      end
    end
    if (cache_valid[addr_index][`CACHE_WAY-1] && (cache_tag[addr_index][`CACHE_WAY-1] == addr_tag)) begin
      hit = 1'b1;
      hit_way = `CACHE_WAY-1;
    end
  end

  logic [1:0] victim_from_mru;
  always_comb begin
    casez (mru_cur)
      4'b???0: victim_from_mru = 2'd0;
      4'b??01: victim_from_mru = 2'd1;
      4'b?011: victim_from_mru = 2'd2;
      default: victim_from_mru = `CACHE_WAY-1;
    endcase
  end

  always_comb begin
    if (!cache_valid[addr_index][0]) victim_way = 2'd0;
    else if (!cache_valid[addr_index][1]) victim_way = 2'd1;
    else if (!cache_valid[addr_index][2]) victim_way = 2'd2;
    else if (!cache_valid[addr_index][`CACHE_WAY-1]) victim_way = `CACHE_WAY-1;
    else victim_way = victim_from_mru;
  end

  always_comb begin
    next_state = curr_state;
    bus1_oe = 1'b0;
    cmd1_drv = `C1_NOP;
    data1_drv = '0;
    addr1_drv = '0;
    bus2_oe = 1'b1;
    cmd2_drv = `C2_NOP;
    data2_drv = '0;
    addr2_drv = '0;

    case (curr_state)
      IDLE: begin
        if (cmd1_is_valid) next_state = GET_OFFSET;
      end

      GET_OFFSET: begin
        next_state = COMPARE_TAG;
      end

      COMPARE_TAG: begin
        if (is_invalidate) begin
          if (hit && cache_dirty[addr_index][hit_way]) next_state = WB_SEND;
          else next_state = SEND_RESPONSE;
        end else begin
          if (hit) next_state = SEND_RESPONSE;
          else if (cache_dirty[addr_index][victim_way]) next_state = WB_SEND;
          else next_state = ALLOC_CMD;
        end
      end

      WB_SEND: begin
        bus2_oe = 1'b1;
        cmd2_drv = `C2_WRITE;
        addr2_drv = {cache_tag[addr_index][target_way], addr_index};
        data2_drv = cache_data[addr_index][target_way][mem_count * `DATA2_BUS_LEN +: `DATA2_BUS_LEN];
        if (mem_count == BURST_MAX) next_state = WB_WAIT;
      end

      WB_WAIT: begin
        bus2_oe = 1'b0;
        if (cmd2_is_valid) begin
          if (is_invalidate) next_state = SEND_RESPONSE;
          else next_state = ALLOC_CMD;
        end
      end

      ALLOC_CMD: begin
        bus2_oe = 1'b1;
        cmd2_drv = `C2_READ;
        addr2_drv = {addr_tag, addr_index};
        next_state = ALLOC_RECV;
      end

      ALLOC_RECV: begin
        bus2_oe = 1'b0;
        if (cmd2_is_valid && mem_count == BURST_MAX)
          next_state = SEND_RESPONSE;
      end

      SEND_RESPONSE: begin
        bus1_oe = 1'b1;
        cmd1_drv = `C1_RESPONSE;
        case (cmd_reg)
          `C1_READ_8:
            data1_drv = {8'h0, cache_data[addr_index][target_way][addr_offset*8 +: 8]};
          `C1_READ_16:
            data1_drv = cache_data[addr_index][target_way][addr_offset*8 +: 16];
          `C1_READ_32: begin
            if (resp_count == 1'b0)
              data1_drv = cache_data[addr_index][target_way][addr_offset*8 +: 16];
            else
              data1_drv = cache_data[addr_index][target_way][addr_offset*8+16 +: 16];
          end
          default: data1_drv = 16'd0;
        endcase

        if (cmd_reg == `C1_READ_32 && resp_count == 1'b0)
          next_state = SEND_RESPONSE;
        else
          next_state = IDLE;
      end
    endcase
  end

endmodule