// dok3-system-architecture-diagram Bun + TypeScript CLI entry
const args = Bun.argv.slice(2);
const stdinText = await new Response(Bun.stdin.stream()).text().catch(() => "");
console.log(JSON.stringify({
  ok: true,
  skill: "dok3-system-architecture-diagram",
  args,
  stdinBytes: stdinText.length,
}, null, 2));
