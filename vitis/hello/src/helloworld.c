/******************************************************************************
* Copyright (C) 2023 Advanced Micro Devices, Inc. All Rights Reserved.
* SPDX-License-Identifier: MIT
******************************************************************************/
/*
 * ddr_exchange.c: ARM-FPGA DDR data exchange demo
 *
 * ARM writes test data to DDR INPUT buffer,
 * sends GO signal to FPGA (via DDR control word),
 * waits for FPGA to process (byte-invert) and write OUTPUT buffer,
 * reads back and verifies.
 */

#include <stdio.h>
#include "platform.h"
#include "xil_cache.h"
#include "xil_printf.h"

/* DDR physical addresses — must match mem_test.v constants:
 *   CTRL_ADDR   = 27'h2000000  →  AXI byte addr 0x10000000
 *   INPUT_ADDR  = 27'h2000800  →  AXI byte addr 0x10004000
 *   OUTPUT_ADDR = 27'h2100000  →  AXI byte addr 0x10800000
 */
#define CTRL_ADDR   0x10000000ULL
#define INPUT_ADDR  0x10004000ULL
#define OUTPUT_ADDR 0x10800000ULL

#define CTRL_GO     0xA5A5A5A5A5A5A5A5ULL
#define CTRL_DONE   0x5A5A5A5A5A5A5A5AULL

#define BUF_SIZE    128

int main()
{
    volatile unsigned long long *ctrl  = (volatile unsigned long long *)CTRL_ADDR;
    volatile unsigned long long *input = (volatile unsigned long long *)INPUT_ADDR;
    volatile unsigned long long *output= (volatile unsigned long long *)OUTPUT_ADDR;
    unsigned long long expected;
    int pass = 1;

    init_platform();

    /* Disable data cache so PL-side DDR writes are visible to PS */
    Xil_DCacheDisable();

    xil_printf("ARM-FPGA DDR Exchange Demo\n\r");
    xil_printf("CTRL:   0x%09llX\n\r", (unsigned long long)CTRL_ADDR);
    xil_printf("INPUT:  0x%09llX\n\r", (unsigned long long)INPUT_ADDR);
    xil_printf("OUTPUT: 0x%09llX\n\r", (unsigned long long)OUTPUT_ADDR);

    /* 1. Write known test pattern to input buffer */
    xil_printf("Writing test data to INPUT...\n\r");
    for (int i = 0; i < BUF_SIZE; i++) {
        input[i] = 0xDEADBEEFCAFEBABEULL + (unsigned long long)i;
    }

    /* 2. Read CTRL before writing (should be 0 or old value) */
    xil_printf("CTRL before GO: 0x%08X%08X\n\r",
               (unsigned int)(*ctrl >> 32), (unsigned int)(*ctrl));

    /* 3. Signal FPGA to start (write GO to control word) */
    xil_printf("Sending GO signal...\n\r");
    *ctrl = CTRL_GO;

    /* 4. Read back to confirm ARM can access DDR at this address */
    xil_printf("CTRL after GO:  0x%08X%08X\n\r",
               (unsigned int)(*ctrl >> 32), (unsigned int)(*ctrl));

    /* 5. Poll until FPGA writes DONE */
    xil_printf("Waiting for FPGA DONE...\n\r");
    int poll_count = 0;
    while (*ctrl != CTRL_DONE) {
        poll_count++;
        if (poll_count > 10000000) {
            xil_printf("TIMEOUT: CTRL=0x%08X%08X after %d polls\n\r",
                       (unsigned int)(*ctrl >> 32), (unsigned int)(*ctrl), poll_count);
            break;
        }
    }
    xil_printf(" received!\n\r");

    /* 4. Verify output buffer: FPGA byte-inverts each 64-bit word */
    xil_printf("Verifying OUTPUT...\n\r");
    for (int i = 0; i < BUF_SIZE; i++) {
        expected = ~(0xDEADBEEFCAFEBABEULL + (unsigned long long)i);
        if (output[i] != expected) {
            xil_printf("  FAIL [%d]: exp 0x%08X%08X, got 0x%08X%08X\n\r",
                       i,
                       (unsigned int)(expected >> 32),
                       (unsigned int)(expected),
                       (unsigned int)(output[i] >> 32),
                       (unsigned int)(output[i]));
            pass = 0;
        }
    }

    if (pass) {
        xil_printf("PASS: all %d words verified.\n\r", BUF_SIZE);
    } else {
        xil_printf("FAILED.\n\r");
    }

    /* 5. Print first 4 output words for sanity */
    xil_printf("\nFirst 4 output words:\n\r");
    for (int i = 0; i < 4; i++) {
        xil_printf("  [%d] 0x%08X%08X\n\r",
                   i,
                   (unsigned int)(output[i] >> 32),
                   (unsigned int)(output[i]));
    }

    cleanup_platform();
    return pass ? 0 : 1;
}
