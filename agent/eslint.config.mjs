import js from "@eslint/js";
import globals from "globals";

export default [
	// ios/ runs in WebKit and is covered by its adapter tests.
	{ ignores: ["node_modules/", "dist/", "ios/", "scripts/fixtures/"] },
	js.configs.recommended,
	{
		languageOptions: { globals: globals.node },
		linterOptions: { reportUnusedDisableDirectives: "error" },
		rules: {
			"no-unused-vars": [
				"error",
				{
					argsIgnorePattern: "^_",
					varsIgnorePattern: "^_",
					caughtErrors: "none",
					ignoreRestSiblings: true,
				},
			],
			// Control characters are matched on purpose to strip them from untrusted text.
			"no-control-regex": "off",
			// Provider errors can carry request headers; a wrapped error leaves its cause out on purpose.
			"preserve-caught-error": "off",
		},
	},
];
