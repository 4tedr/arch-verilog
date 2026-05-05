`ifndef DEFINES_SVH
`define DEFINES_SVH

`define ADDRESS_LEN 17
`define TAG_LEN 7
`define INDEX_LEN 4
`define OFFSET_LEN 6

`define CACHE_WAY 4
`define CACHE_SET_COUNT 16
`define CACHE_LINE_SIZE 64
`define CACHE_LINE_COUNT 64
`define CACHE_SIZE 4096
`define MEMORY_SIZE 131072

`define ADDR1_BUS_LEN 11
`define ADDR2_BUS_LEN 11
`define DATA1_BUS_LEN 16
`define DATA2_BUS_LEN 16
`define CTR1_BUS_LEN 3
`define CTR2_BUS_LEN 3

`define C1_NOP 3'b000
`define C1_READ_8 3'b001
`define C1_WRITE_8 3'b010
`define C1_READ_16 3'b011
`define C1_WRITE_16 3'b100
`define C1_READ_32 3'b101
`define C1_WRITE_32 3'b110
`define C1_INVALIDATE 3'b111

`define C1_RESPONSE 3'b001

`define C2_NOP 3'b000
`define C2_READ 3'b001
`define C2_WRITE 3'b010
`define C2_RESPONSE 3'b011

`endif
