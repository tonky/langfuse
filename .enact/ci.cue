package enact

pipeline: {
	ci: {
		gate: true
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
			// langfuse-speed v2: refresh cached enact-linux-x86_64 binary
			inputs: [".enact/ci.cue"]
			fetch: """
				set -euo pipefail
				mkdir -p bin/linux-x86_64
				base="https://github.com/tonky/langfuse/releases/download/enact-bin-7bf3b4dff3a4409e"
				curl -fsSL "$base/enact-linux-x86_64" -o bin/linux-x86_64/enact
				curl -fsSL "$base/enve-linux-x86_64" -o bin/linux-x86_64/enve
				curl -fsSL "$base/enact-ebpf-loader-linux-x86_64" -o bin/linux-x86_64/enact-ebpf-loader
				chmod +x bin/linux-x86_64/enact bin/linux-x86_64/enve bin/linux-x86_64/enact-ebpf-loader
				"""
		}
		workers: {
			standard: {
				preset:          "github-public"
				labels: [
					"ubuntu-26.04",
				]
				tier:            "on_demand"
				available:       20
				cost_per_min:    0
				timeout_minutes: 60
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
