package enact

pipeline: {
	ci: {
		gate:           true
		soft_placement: {fallback_seconds: 15}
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
			inputs: [".enact/ci.cue"]
			fetch: """
				set -euo pipefail
				arch="$(uname -m)"
				case "$arch" in
				  x86_64|amd64)
				    arch="x86_64"
				    S_enact="4d79be9c53c132dca8eb7355ee02f87a72c49c6ae6b444a5c69aaff00d3cab76"
				    S_enve="7180ed5031992354190f1378012af6817391dbe3a61892c9d102c84dbfa05f5a"
				    S_loader="912220adb2c61705b61e916b12731ccec1cf81f862dd3f9435e8961074331bb3"
				    ;;
				  aarch64|arm64)
				    arch="aarch64"
				    S_enact="47f49693264767d32b74c67405adefe33cea5209260e4904a773cd88e1e71afb"
				    S_enve="d78635dbc6e4b4b53a1513803adc8820bd35a6502cc2b338b48619423d6b155c"
				    S_loader="26e525de661e6afa78cb400c3bd3e6defae766fa94f47c9641e022ce9de906ff"
				    ;;
				  *) echo "unsupported arch: $arch" >&2; exit 1 ;;
				esac
				mkdir -p "bin/linux-${arch}"
				tag="enact-bin-4a24790e454dc60d-cb-9c566929b171"
				base="https://github.com/tonky/langfuse/releases/download/$tag"
				curl -fsSL --retry 4 --retry-all-errors --retry-delay 2 --connect-timeout 20 --max-time 120 "$base/enact-linux-${arch}" -o "bin/linux-${arch}/enact"
				curl -fsSL --retry 4 --retry-all-errors --retry-delay 2 --connect-timeout 20 --max-time 120 "$base/enve-linux-${arch}" -o "bin/linux-${arch}/enve"
				curl -fsSL --retry 4 --retry-all-errors --retry-delay 2 --connect-timeout 20 --max-time 120 "$base/enact-ebpf-loader-linux-${arch}" -o "bin/linux-${arch}/enact-ebpf-loader"
				printf '%s  %s\n%s  %s\n%s  %s\n' "$S_enact" "bin/linux-${arch}/enact" "$S_enve" "bin/linux-${arch}/enve" "$S_loader" "bin/linux-${arch}/enact-ebpf-loader" | sha256sum -c --quiet -
				chmod +x "bin/linux-${arch}/enact" "bin/linux-${arch}/enve" "bin/linux-${arch}/enact-ebpf-loader"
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
			// 	throughput:      1.35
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
				labels: ["self-hosted", "Linux", "X64", "tonky-ci"], host_id: "l7", tier: "dedicated", available: 1, cost_per_min: 0.006, throughput: 0.95, timeout_minutes: 60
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
