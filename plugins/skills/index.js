// Generated into each distribution by build-plugins.ts.
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const root = new URL("./", import.meta.url);
const kind = JSON.parse(readFileSync(new URL("package.json", root), "utf8")).name.split("/").at(-1);

function packageSkills() {
  const dir = fileURLToPath(new URL("skills/", root));
  return readdirSync(dir, { withFileTypes: true })
    .filter((entry) => entry.isDirectory())
    .sort((a, b) => a.name.localeCompare(b.name))
    .map((entry) => {
      const path = join(dir, entry.name, "SKILL.md");
      const source = readFileSync(path, "utf8");
      const frontmatter = source.match(/^---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)/);
      if (!frontmatter) throw new Error(`Missing skill frontmatter: ${path}`);
      const metadata = Bun.YAML.parse(frontmatter[1]);
      return {
        id: metadata.name,
        name: metadata.name,
        description: metadata.description,
        autoinvoke: metadata["disable-model-invocation"] !== true,
        path,
        content: source.slice(frontmatter[0].length),
      };
    });
}

async function registerGitHub(ctx) {
  const { mcpServers } = JSON.parse(readFileSync(new URL(".mcp.json", root), "utf8"));
  const name = "github-review";
  const server = mcpServers[name];
  const token = process.env.GITHUB_MCP_TOKEN?.trim();
  await ctx.mcp.transform((draft) => {
    if (draft.get(name)) return;
    draft.set(name, {
      type: "remote",
      url: server.url,
      headers: token ? {
        ...server.headers,
        Authorization: server.headers.Authorization.replace("${GITHUB_MCP_TOKEN}", () => token),
      } : { "X-MCP-Toolsets": server.headers["X-MCP-Toolsets"] },
      oauth: false,
      disabled: !token,
    });
  });
}

export default {
  id: `agents-scaffold-${kind}`,
  async setup(ctx) {
    const skills = packageSkills();
    await ctx.skill.transform((draft) => {
      const names = new Set(draft.list().map((skill) => skill.name));
      for (const skill of skills) {
        if (!names.has(skill.name)) draft.add(skill);
      }
    });
    if (kind === "review") {
      await ctx.command.transform((draft) => {
        for (const skill of skills.filter((item) => !item.autoinvoke)) {
          draft.add({
            name: `agents-scaffold-${skill.name}`,
            description: skill.description,
            async execute({ sessionID, prompt, delivery }) {
              await ctx.session.prompt({
                ...prompt,
                sessionID,
                delivery,
                text: [skill.content, prompt.text].filter(Boolean).join("\n\n"),
              });
            },
          });
        }
      });
      await registerGitHub(ctx);
    }
  },
};
