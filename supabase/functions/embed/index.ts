// Gera embeddings de 384 dimensões com o modelo gte-small, embutido no Supabase Edge Runtime.
const session = new Supabase.ai.Session("gte-small");
const MAX_ITEMS = 20;
const MAX_CHARS = 2000;

// A assinatura do JWT é validada pelo gateway ("Verify JWT" precisa ficar ligado).
// Aqui só conferimos o papel, porque a chave pública anon também passaria pelo gateway.
const getRole = (req: Request) => {
  try {
    const payload = req.headers.get("authorization")!.split(".")[1];
    return JSON.parse(atob(payload.replace(/-/g, "+").replace(/_/g, "/"))).role;
  } catch {
    return null;
  }
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (getRole(req) !== "service_role") {
    return json({ error: "Não autorizado" }, 401);
  }
  const { input } = await req.json().catch(() => ({}));
  const valid = Array.isArray(input) && input.length > 0 && input.length <= MAX_ITEMS &&
    input.every((text) => typeof text === "string" && text.trim());
  if (!valid) return json({ error: `Envie "input" com 1 a ${MAX_ITEMS} textos` }, 400);

  const embeddings = [];
  for (const text of input) {
    embeddings.push(await session.run(text.slice(0, MAX_CHARS), { mean_pool: true, normalize: true }));
  }
  return json({ model: "gte-small", embeddings });
});
