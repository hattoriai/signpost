# The policy macros, without parentheses. An app gets the same with
# `import_deps: [:signpost]` in its own .formatter.exs.
locals_without_parens = [
  defaults: 1,
  path: 1,
  path: 2,
  disallow: 1,
  sitemap: 1,
  llms_txt: 1,
  markdown: 1,
  group: 2
]

[
  import_deps: [:plug],
  inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{ex,exs}"],
  locals_without_parens: locals_without_parens,
  export: [locals_without_parens: locals_without_parens]
]
