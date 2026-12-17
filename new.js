#!/usr/bin/env -S bun
import { chmodSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

const ROOT = import.meta.dirname,
  TMPL_DIR = join(ROOT, "tmpl"),
  NAME_RE = /^[a-z][a-z0-9_-]*$/,
  USAGE =
    "Usage: ./new.js <name> [description] [--org <org>] [--no-work]",
  parseArgs = (argv) => {
    let org = "",
      no_work = false;
    const pos_li = [];
    for (let i = 0; i < argv.length; ++i) {
      const arg = argv[i];
      if (arg === "--org") {
        org = argv[++i] ?? "";
      } else if (arg === "--no-work") {
        no_work = true;
      } else if (arg === "-h" || arg === "--help") {
        console.log(USAGE);
        process.exit(0);
      } else if (arg.startsWith("-")) {
        throw new Error("unknown option: " + arg);
      } else {
        pos_li.push(arg);
      }
    }
    const name = pos_li[0] ?? "",
      description = pos_li[1] ?? "MoonBit wasm-gc library package " + name;
    if (!NAME_RE.test(name)) {
      throw new Error("invalid package name '" + name + "', must match " + NAME_RE);
    }
    return { name, description, org, no_work };
  },
  readRootMeta = () => {
    const mod_text = readFileSync(join(ROOT, "moon.mod"), "utf8"),
      name_match = mod_text.match(/^name\s*=\s*"([^"]+)"/m),
      repo_match = mod_text.match(/^repository\s*=\s*"([^"]+)"/m),
      default_org = (name_match?.[1] ?? "3tieto/mooncf").split("/")[0],
      repository = repo_match?.[1] ?? "https://github.com/net3-run/mooncf",
      mdt_li = readFileSync(join(ROOT, "README.mdt"), "utf8").split("\n"),
      badge_line = mdt_li[0] ?? "",
      lang_bar_line = mdt_li[2] ?? "";
    return { default_org, repository, badge_line, lang_bar_line };
  },
  buildPkgBadges = (badge_line, name) =>
    badge_line
      .replaceAll("https://atomgit.com/net3/mooncf)", "https://atomgit.com/net3/mooncf/tree/main/" + name + ")")
      .replaceAll("https://github.com/net3-run/mooncf)", "https://github.com/net3-run/mooncf/tree/main/" + name + ")"),
  buildLangBar = (lang_bar_line, name) =>
    lang_bar_line.replaceAll("/blob/main/i18n/", "/blob/main/" + name + "/i18n/"),
  renderTemplate = (rel_path, vars) => {
    let text = readFileSync(join(TMPL_DIR, rel_path), "utf8");
    for (const [key, val] of Object.entries(vars)) {
      text = text.replaceAll("{{" + key + "}}", val);
    }
    return text;
  },
  writeFile = (abs_path, content) => {
    mkdirSync(dirname(abs_path), { recursive: true });
    writeFileSync(abs_path, content);
  },
  addToMoonWork = (name) => {
    const work_path = join(ROOT, "moon.work"),
      entry = '  "./' + name + '",';
    let text = readFileSync(work_path, "utf8");
    if (text.includes('"./' + name + '"')) return false;
    text = text.replace(/\n]\s*$/, "\n" + entry + "\n]\n");
    writeFileSync(work_path, text);
    return true;
  },
  addToMoonIgnore = (name) => {
    const ignore_path = join(ROOT, ".moonignore"),
      entry = name + "/";
    let text = readFileSync(ignore_path, "utf8");
    if (text.split("\n").includes(entry)) return false;
    text = text.replace(
      "# build outputs and host-only tooling",
      entry + "\n\n# build outputs and host-only tooling",
    );
    writeFileSync(ignore_path, text);
    return true;
  };

const { name, description, org: org_arg, no_work } = parseArgs(process.argv.slice(2)),
  meta = readRootMeta(),
  org = org_arg || meta.default_org,
  pkg_dir = join(ROOT, name);

if (existsSync(pkg_dir)) {
  throw new Error("directory already exists: " + pkg_dir);
}

const ident = name.replaceAll("-", "_"),
  vars = {
    NAME: ident,
    PKG_DIR: name,
    FULL_NAME: org + "/" + name,
    DESCRIPTION: description,
    REPOSITORY: meta.repository,
    REPO_BADGES: buildPkgBadges(meta.badge_line, name),
    LANG_BAR: buildLangBar(meta.lang_bar_line, name),
  },
  file_li = [
    ["moon.mod.tmpl", "moon.mod"],
    ["moon.pkg.tmpl", "moon.pkg"],
    ["moonignore.tmpl", ".moonignore"],
    ["lib.mbt.tmpl", ident + ".mbt"],
    ["lib_test.mbt.tmpl", ident + "_test.mbt"],
    ["README.mdt.tmpl", "README.mdt"],
    ["zh/README.md.tmpl", "i18n/zh/README.md"],
  ];

for (const [tmpl_rel, out_rel] of file_li) {
  writeFile(join(pkg_dir, out_rel), renderTemplate(tmpl_rel, vars));
}
chmodSync(join(ROOT, "new.js"), 0o755);

const work_added = !no_work && addToMoonWork(name),
  ignore_added = addToMoonIgnore(name);

console.log("created package " + vars.FULL_NAME + " at ./" + name);
if (work_added) console.log("registered ./" + name + " in moon.work");
if (ignore_added) console.log("added " + name + "/ to .moonignore");
console.log("\nnext:");
console.log("  moon check --target wasm-gc --deny-warn");
console.log("  moon test --target wasm-gc -p " + vars.FULL_NAME);
console.log("  i18n-site -w " + name + " --plain");
console.log("  bun x mdt " + name);
