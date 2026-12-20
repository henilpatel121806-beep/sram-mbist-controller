`timescale 1ns / 1ps

package mbist_verif_pkg;

    typedef enum logic [2:0] {
        FAULT_NONE       = 3'd0,
        FAULT_SAF0       = 3'd1,
        FAULT_SAF1       = 3'd2,
        FAULT_TF_RISE    = 3'd3,
        FAULT_TF_FALL    = 3'd4,
        FAULT_CF_INV     = 3'd5,
        FAULT_ADDR_ALIAS = 3'd6
    } fault_type_e;

    // 1. Constrained-Random BIST Test Scenario Transaction
    class mbist_txn;
        rand int          id;
        rand bit          pattern_sel;     // 0: Solid, 1: Checkerboard
        rand bit          stop_on_fail;    // 0: Full scan, 1: Halt on first fault
        rand fault_type_e fault_type;
        rand logic [7:0]  fault_addr;
        rand logic [7:0]  aggressor_addr;
        rand logic [4:0]  fault_bit;

        // Observed BIST Results
        bit               obs_pass;
        bit               obs_fail_flag;
        logic [7:0]       obs_fail_addr;
        logic [31:0]      obs_fail_mask;
        logic [2:0]       obs_fail_elem;
        logic [15:0]      obs_fail_count;

        constraint c_valid_scenario {
            id >= 0;
            aggressor_addr != fault_addr;
            fault_type dist {
                FAULT_NONE       := 3,
                FAULT_SAF0       := 2,
                FAULT_SAF1       := 2,
                FAULT_TF_RISE    := 2,
                FAULT_TF_FALL    := 2,
                FAULT_CF_INV     := 2,
                FAULT_ADDR_ALIAS := 2
            };
        }

        function string sprint();
            return $sformatf("ID=%0d | Pat=%s | StopOnFail=%0b | Fault=%s | Victim=0x%02h | Aggr=0x%02h | Bit=%0d",
                             id, pattern_sel ? "CHKB" : "SOLID", stop_on_fail,
                             fault_type.name(), fault_addr, aggressor_addr, fault_bit);
        endfunction
    endclass

    // 2. Functional Coverage Collector
    class mbist_cov;
        mbist_txn txn;

        covergroup cg_mbist;
            cp_pattern: coverpoint txn.pattern_sel {
                bins solid        = {1'b0};
                bins checkerboard = {1'b1};
            }
            cp_stop_mode: coverpoint txn.stop_on_fail {
                bins full_run     = {1'b0};
                bins halt_on_fail = {1'b1};
            }
            cp_fault_type: coverpoint txn.fault_type {
                bins clean      = {FAULT_NONE};
                bins saf0       = {FAULT_SAF0};
                bins saf1       = {FAULT_SAF1};
                bins tf_rise    = {FAULT_TF_RISE};
                bins tf_fall    = {FAULT_TF_FALL};
                bins cf_inv     = {FAULT_CF_INV};
                bins addr_alias = {FAULT_ADDR_ALIAS};
            }
            cp_addr_region: coverpoint txn.fault_addr {
                bins first_addr = {8'h00};
                bins low_range  = {[8'h01:8'h7F]};
                bins high_range = {[8'h80:8'hFE]};
                bins last_addr  = {8'hFF};
            }
            cp_bit_pos: coverpoint txn.fault_bit {
                bins lsb      = {5'd0};
                bins mid_bits = {[5'd1:5'd30]};
                bins msb      = {5'd31};
            }
            cx_pat_x_fault: cross cp_pattern, cp_fault_type;
        endgroup

        function new();
            cg_mbist = new();
        endfunction

        function void sample(mbist_txn t);
            this.txn = t;
            cg_mbist.sample();
        endfunction

        function real get_cov();
            return cg_mbist.get_inst_coverage();
        endfunction
    endclass

    // 3. Generator (Directed Corner Cases + Constrained-Random Sweep)
    class mbist_gen;
        mailbox #(mbist_txn) gen2drv;
        mailbox #(mbist_txn) gen2sb;
        event                drv_done;
        int                  num_random_runs;

        function new(mailbox #(mbist_txn) g2d, mailbox #(mbist_txn) g2s, event done_ev, int n_rand = 24);
            this.gen2drv         = g2d;
            this.gen2sb          = g2s;
            this.drv_done        = done_ev;
            this.num_random_runs = n_rand;
        endfunction

        task run();
            mbist_txn t, t_sb;
            int id_cnt = 0;

            fault_type_e directed_faults[8] = '{
                FAULT_NONE, FAULT_NONE,
                FAULT_SAF0, FAULT_SAF1,
                FAULT_TF_RISE, FAULT_TF_FALL,
                FAULT_CF_INV, FAULT_ADDR_ALIAS
            };

            foreach (directed_faults[i]) begin
                t = new();
                assert(t.randomize() with {
                    id           == id_cnt;
                    fault_type   == directed_faults[i];
                    pattern_sel  == (i % 2);
                    stop_on_fail == (i == 2 || i == 5);
                    if (i == 2) { fault_addr == 8'h00; fault_bit == 5'd0;  }
                    if (i == 3) { fault_addr == 8'hFF; fault_bit == 5'd31; }
                });
                $display("[%0t] [GEN-DIR] %s", $time, t.sprint());
                t_sb = new t;
                gen2drv.put(t);
                gen2sb.put(t_sb);
                @(drv_done);
                id_cnt++;
            end

            repeat (num_random_runs) begin
                t = new();
                assert(t.randomize() with { id == id_cnt; });
                $display("[%0t] [GEN-RND] %s", $time, t.sprint());
                t_sb = new t;
                gen2drv.put(t);
                gen2sb.put(t_sb);
                @(drv_done);
                id_cnt++;
            end
        endtask
    endclass

    // 4. Driver (Synchronized to New Run Handshake)
    class mbist_drv;
        virtual mbist_if #(8, 32) vif;
        mailbox #(mbist_txn)      gen2drv;
        event                     drv_done;

        function new(virtual mbist_if #(8, 32) v, mailbox #(mbist_txn) g2d, event done_ev);
            this.vif      = v;
            this.gen2drv  = g2d;
            this.drv_done = done_ev;
        endfunction

        task run();
            mbist_txn t;
            vif.drv_cb.bist_start     <= 1'b0;
            vif.drv_cb.pattern_sel    <= 1'b0;
            vif.drv_cb.stop_on_fail   <= 1'b0;
            vif.drv_cb.fault_type     <= FAULT_NONE;
            vif.drv_cb.fault_addr     <= 8'h00;
            vif.drv_cb.aggressor_addr <= 8'h01;
            vif.drv_cb.fault_bit      <= 5'd0;

            forever begin
                gen2drv.get(t);
                @(vif.drv_cb);
                vif.drv_cb.pattern_sel    <= t.pattern_sel;
                vif.drv_cb.stop_on_fail   <= t.stop_on_fail;
                vif.drv_cb.fault_type     <= t.fault_type;
                vif.drv_cb.fault_addr     <= t.fault_addr;
                vif.drv_cb.aggressor_addr <= t.aggressor_addr;
                vif.drv_cb.fault_bit      <= t.fault_bit;
                vif.drv_cb.bist_start     <= 1'b1;

                @(vif.drv_cb);
                vif.drv_cb.bist_start     <= 1'b0;

                // Ensure previous run's bist_done has cleared before waiting for completion
                wait (vif.bist_done === 1'b0);
                wait (vif.bist_done === 1'b1);
                repeat (2) @(vif.drv_cb);
                -> drv_done;
            end
        endtask
    endclass

    // 5. Monitor
    class mbist_mon;
        virtual mbist_if #(8, 32) vif;
        mailbox #(mbist_txn)      mon2sb;

        function new(virtual mbist_if #(8, 32) v, mailbox #(mbist_txn) m2s);
            this.vif    = v;
            this.mon2sb = m2s;
        endfunction

        task run();
            mbist_txn obs;
            bit prev_done = 1'b0;
            forever begin
                @(posedge vif.clk);
                if (vif.rst_n && vif.bist_done && !prev_done) begin
                    obs                = new();
                    obs.pattern_sel    = vif.pattern_sel;
                    obs.stop_on_fail   = vif.stop_on_fail;
                    obs.fault_type     = fault_type_e'(vif.fault_type);
                    obs.fault_addr     = vif.fault_addr;
                    obs.aggressor_addr = vif.aggressor_addr;
                    obs.fault_bit      = vif.fault_bit;
                    obs.obs_pass       = vif.bist_pass;
                    obs.obs_fail_flag  = vif.fail_flag;
                    obs.obs_fail_addr  = vif.fail_addr;
                    obs.obs_fail_mask  = vif.fail_bit_mask;
                    obs.obs_fail_elem  = vif.fail_element;
                    obs.obs_fail_count = vif.fail_count;
                    mon2sb.put(obs);
                end
                prev_done = vif.rst_n ? vif.bist_done : 1'b0;
            end
        endtask
    endclass

    // 6. Self-Checking Scoreboard
    class mbist_sb;
        mailbox #(mbist_txn) gen2sb;
        mailbox #(mbist_txn) mon2sb;
        mbist_cov            cov;

        int total_runs   = 0;
        int passed_runs  = 0;
        int failed_runs  = 0;

        function new(mailbox #(mbist_txn) g2s, mailbox #(mbist_txn) m2s, mbist_cov c);
            this.gen2sb = g2s;
            this.mon2sb = m2s;
            this.cov    = c;
        endfunction

        task run();
            mbist_txn exp_t, obs_t;
            bit exp_pass;
            logic [31:0] exp_mask;
            bit addr_ok;

            forever begin
                gen2sb.get(exp_t);
                mon2sb.get(obs_t);
                total_runs++;
                cov.sample(obs_t);

                exp_pass = (exp_t.fault_type == FAULT_NONE);
                exp_mask = (32'h1 << exp_t.fault_bit);

                if (exp_pass) begin
                    if (obs_t.obs_pass === 1'b1 && obs_t.obs_fail_flag === 1'b0) begin
                        passed_runs++;
                        $display("[%0t] [SB PASS] Run %0d Clean SRAM Verified (Pat=%s)",
                                 $time, exp_t.id, exp_t.pattern_sel ? "CHKB" : "SOLID");
                    end else begin
                        failed_runs++;
                        $error("[%0t] [SB ERROR] Run %0d False Fail on Clean SRAM!", $time, exp_t.id);
                    end
                end else begin
                    if (exp_t.fault_type == FAULT_ADDR_ALIAS) begin
                        addr_ok  = (obs_t.obs_fail_addr == exp_t.fault_addr) || (obs_t.obs_fail_addr == exp_t.aggressor_addr);
                        exp_mask = 32'hFFFF_FFFF;
                    end else begin
                        addr_ok  = (obs_t.obs_fail_addr == exp_t.fault_addr);
                    end

                    if (obs_t.obs_pass === 1'b0 && obs_t.obs_fail_flag === 1'b1 &&
                        addr_ok && (obs_t.obs_fail_mask == exp_mask)) begin
                        passed_runs++;
                        $display("[%0t] [SB PASS] Run %0d Caught %s @ Addr=0x%02h Mask=0x%08h (Elem=M%0d, Count=%0d)",
                                 $time, exp_t.id, exp_t.fault_type.name(),
                                 obs_t.obs_fail_addr, obs_t.obs_fail_mask,
                                 obs_t.obs_fail_elem - 1, obs_t.obs_fail_count);
                    end else begin
                        failed_runs++;
                        $error("[%0t] [SB ERROR] Run %0d Defect Mismatch! Fault=%s ExpAddr=0x%02h ObsAddr=0x%02h ExpMask=0x%08h ObsMask=0x%08h",
                               $time, exp_t.id, exp_t.fault_type.name(),
                               exp_t.fault_addr, obs_t.obs_fail_addr, exp_mask, obs_t.obs_fail_mask);
                    end
                end
            end
        endtask

        function void report();
            $display("\n=======================================================");
            $display("         MARCH C- SRAM BIST VERIFICATION SUMMARY       ");
            $display("=======================================================");
            $display("  Total BIST Runs     : %0d", total_runs);
            $display("  Verified Runs       : %0d", passed_runs);
            $display("  Mismatches / Errors : %0d", failed_runs);
            $display("  Functional Coverage : %0.2f%%", cov.get_cov());
            $display("  OVERALL STATUS      : %s", (failed_runs == 0 && total_runs > 0) ? "[PASS]" : "[FAIL]");
            $display("=======================================================\n");
        endfunction
    endclass

endpackage