package enact

pipeline: {
	ci: {
		gate:           true
		plan_artifact:  true
		soft_placement: {fallback_seconds: 15, ranked_fallback: true, weight_by_planned_host: true}
		scheduler: {makespan_tolerance: 1.05, default_task_sec: 180}
		history: {workflow: ".github/workflows/ci.yml"}
		concurrency: {
			max_parallel_jobs: 20
		}
		remote_cache: {
			secrets: {
				bucket:                 "R2_BUCKET"
				access_key_id:          "R2_ACCESS_KEY_ID"
				secret_access_key:      "R2_SECRET_ACCESS_KEY"
				read_access_key_id:     "R2_READ_ACCESS_KEY_ID"
				read_secret_access_key: "R2_READ_SECRET_ACCESS_KEY"
			}
			public_url: "https://langfuse-cache.tonky.dev"
			public_key: "enve-r2-1:ckHPTeWVef6mba+1AwWHjKYCsUWKPfP9IXPm5YXNoHg="
			repo:       "tonky/langfuse"
			branch:     "enact"
		}
		binaries: {
			dest:   "job_local"
			inputs: [".enact/ci.cue"]
			fetch: """
				set -euo pipefail
				case "$(uname -m)" in
				  aarch64|arm64) P=linux-aarch64; S_enact="62b8cdcab241e8297f8f8de9e69d6587e35df87f1cf54602286965b7c98b7839"; S_enve="9dbb6bac081c80b786738bc586142969dfbca34e7d073487386f75ff862dcf1e"; S_loader="427e6d20b9e9a4de365ff8f391d02827140f15fafa56ca817b893829a34c753d" ;;
				  *) P=linux-x86_64; S_enact="c83232c35f18b4d03b0722df75432db90190f62ec3af0b4fd6840d83569f9887"; S_enve="485f6451b6ebdeed4fc5fb977aba43df036553cb8581bdac00072f9493a2bfb4"; S_loader="8b01d4049c8955e1a83c954291c8b696aaa8246cf43af745013ddde519ce3e14" ;;
				esac
				tag="enact-bin-f071aeba26687c75-cb-9c566929b171"
				base="https://github.com/tonky/langfuse/releases/download/$tag"
				dest="${ENACT_BINARIES_DIR:?}/$P"
				mkdir -p "$dest"
				bins=(enact enve enact-ebpf-loader)
				verify_bins() { local s="${2:-}"; printf '%s  %s\\n%s  %s\\n%s  %s\\n' "$S_enact" "$1/enact$s" "$S_enve" "$1/enve$s" "$S_loader" "$1/enact-ebpf-loader$s" | sha256sum -c --quiet -; }
				dl() { for b in "${bins[@]}"; do curl -fsSL --retry 4 --retry-all-errors --retry-delay 2 --connect-timeout 20 --max-time 120 "$base/$b-$P" -o "$1/$b$2"; done; }
				if [ -n "${ENACT_HOST_CACHE:-}" ] && [ -d "$ENACT_HOST_CACHE" ]; then
				  cdir="$ENACT_HOST_CACHE/shared/enact-bin/$tag/$P"
				  mkdir -p "$cdir"
				  ( flock -x 9
				    trap 'rm -f "$cdir"/*.tmp.$$' EXIT
				    if [ ! -f "$cdir/.complete" ] || ! verify_bins "$cdir"; then
				      rm -f "$cdir/.complete"
				      dl "$cdir" ".tmp.$$"
				      verify_bins "$cdir" ".tmp.$$"
				      for b in "${bins[@]}"; do chmod +x "$cdir/$b.tmp.$$" && mv -f "$cdir/$b.tmp.$$" "$cdir/$b"; done
				      touch "$cdir/.complete"
				    fi
				    cp -p "$cdir/enact" "$cdir/enve" "$cdir/enact-ebpf-loader" "$dest/"
				  ) 9>"$cdir/.lock"
				else
				  dl "$dest" "" && chmod +x "$dest/enact" "$dest/enve" "$dest/enact-ebpf-loader"
				fi
				verify_bins "$dest"
				"""
		}
		workers: {
			github: {
				preset: "github-public", labels: ["ubuntu-26.04"], quota_group: "github-public"
				tier: "on_demand", available: 20, cost_per_min: 0
				setup_overhead_sec: 80
				throughput:         0.75
				timeout_minutes:    60
			}
			// TODO(057-sol): Re-enable mac1 (ARM64) once the 3 unpublished aarch64-linux closures
			// (pnpm-12.16.1, clickhouse-26.9.5.2, golang-migrate-4.19.1) are signed & pushed to langfuse-cache.tonky.dev.
			// "mac1": {
			// 	labels:          ["self-hosted", "Linux", "ARM64", "tonky-ci"]
			// 	host_id:         "mac1"
			// 	tier:            "dedicated"
			// 	available:       1
			// 	cost_per_min:    0.010
			// 	throughput:      1.6
			// 	timeout_minutes: 60
			// 	pool: {
			// 		cpus:      16
			// 		memory_mb: 36864
			// 		quantization: {
			// 			label_prefix:       "tonky-ci"
			// 			cpu_step:           1
			// 			memory_step_mb:     1024
			// 			runtime_reserve_mb: 2048
			// 			min: {cpus: 1, memory_mb: 4096}
			// 			max: {cpus: 6, memory_mb: 13312}
			// 			control: {cpus: 2, memory_mb: 6144}
			// 		}
			// 	}
			// }
			"standard": {
				labels:          ["self-hosted", "Linux", "X64", "tonky-ci"]
				host_id:         "ibp8"
				tier:            "dedicated"
				available:       1
				cost_per_min:    0.010
				timeout_minutes: 60
				pool: {
					cpus:      14
					memory_mb: 28672
					quantization: {
						label_prefix:       "tonky-ci"
						cpu_step:           1
						memory_step_mb:     1024
						runtime_reserve_mb: 2048
						min: {cpus: 1, memory_mb: 4096}
						max: {cpus: 6, memory_mb: 13312}
						control: {cpus: 2, memory_mb: 6144}
					}
				}
			}
			l7: {
				labels: ["self-hosted", "Linux", "X64", "tonky-ci"], host_id: "l7", tier: "dedicated", available: 1, cost_per_min: 0.006, throughput: 1.35, timeout_minutes: 60
				pool: {
					cpus: 16, memory_mb: 13312
					quantization: {
						label_prefix:       "tonky-ci"
						cpu_step:           1
						memory_step_mb:     1024
						runtime_reserve_mb: 2048
						min: {cpus: 1, memory_mb: 4096}
						max: {cpus: 8, memory_mb: 8192}
						control: {cpus: 2, memory_mb: 6144}
					}
				}
			}
		}
	}
	workflows: {
		ci: {
			layout:   "staged"
			services: "on_demand"
			triggers: {
				pull_request: branches: ["enact"]
			}
			stages: _stages
		}
	}
}
