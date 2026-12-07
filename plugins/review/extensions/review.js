import { readFileSync } from "node:fs";

export default function (pi) {
  const { mcpServers } = JSON.parse(readFileSync(new URL("../.mcp.json", import.meta.url), "utf8"));
  const name = "github-review";
  const server = mcpServers[name];
  const token = process.env.GITHUB_MCP_TOKEN?.trim();
  pi.registerMcpServer(name, {
    url: server.url,
    headers: token ? {
      ...server.headers,
      Authorization: server.headers.Authorization.replace("${GITHUB_MCP_TOKEN}", () => token),
    } : { "X-MCP-Toolsets": server.headers["X-MCP-Toolsets"] },
    enabled: Boolean(token),
  });
}
