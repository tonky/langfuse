package enact

import "enact.dev/schema"

pipeline: schema.#Pipeline & {
	name:              "langfuse"
	service_instances: "declared"
	env: TZ: "UTC"

	toolchain: node: {
		package_manager: "pnpm"
		install:         "sh .enact/scripts/node-install.sh"
	}

	workspace_scope: {
		include: [
			".enact/**",
			".enve*",
			".env.dev.example",
			"cue.mod/**",
			".github/**",
			".forgejo/**",
			".gitea/**",
			".gitignore",
			"*.lock",
			"*-lock.yaml",
			"package.json",
			"package-lock.json",
			"pnpm-workspace.yaml",
			"turbo.json",
			"patches/**",
		]
		ignore: [
			".actrc",
			"**/.devcontainer/**",
			"**/.editorconfig",
			"**/.gitattributes",
			"**/.idea/**",
			"**/.vscode/**",
		]
	}
}
