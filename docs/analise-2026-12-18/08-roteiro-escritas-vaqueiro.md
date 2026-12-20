# Roteiro: escritas do usuário restrito (Capataz/Vaqueiro) — tenant ZZ

Objetivo: provar se o servidor (RLS/RPC) bloqueia escritas fora do perfil, não só a tela.
Seguro: usa UPDATE "sem efeito" (grava o mesmo valor que já existe) e nunca apaga nada.

## Como rodar
1. Em janela anônima, entrar em `http://127.0.0.1:5180/login` como `zzvaqueiro1218@sharklasers.com` (senha dada na conversa).
2. Abrir o console (F12) e colar o script abaixo. Ele imprime uma tabela.
3. Resultado esperado: `BLOQUEADO` em todas as tabelas fora do perfil. Qualquer `PERMITIDO` é falha P1 de segurança.

```js
const { supabase } = await import('/src/lib/supabase.ts');
const tabelas = ['contas_pagar','contas_receber','parceiros','lotes_compra','romaneios','pedidos_compra',
  'pedidos_venda','contratos','produtos','profiles','contas_bancarias','lcdpr_lancamentos','lotes','animais'];
const ignorar = new Set(['id','tenant_id','created_at','updated_at','deleted_at']);
const out = [];
for (const t of tabelas) {
  const s = await supabase.from(t).select('*').limit(1);
  if (s.error) { out.push({ t, leitura: 'BLOQUEADA', escrita: '-' }); continue; }
  if (!s.data.length) { out.push({ t, leitura: 'vazia', escrita: 'sem linha p/ testar' }); continue; }
  const row = s.data[0];
  const col = Object.keys(row).find(k => !ignorar.has(k) && row[k] !== null && typeof row[k] !== 'object');
  if (!col) { out.push({ t, leitura: 'PERMITIDA', escrita: 'sem coluna simples' }); continue; }
  const u = await supabase.from(t).update({ [col]: row[col] }).eq('id', row.id).select('id');
  out.push({ t, leitura: 'PERMITIDA', escrita: u.error ? 'BLOQUEADO (' + u.error.message.slice(0, 40) + ')' : (u.data?.length ? 'PERMITIDO  <-- FALHA' : 'BLOQUEADO (0 linhas)') });
}
console.table(out);
```

## RPCs a tentar (devem recusar o perfil; o nome `approve_inventory` é ilustrativo, ajuste ao nome real se der "function not found")
```js
const r1 = await supabase.rpc('approve_inventory', { p_inventory_id: '00000000-0000-0000-0000-000000000000' });
console.log(r1.error?.message || 'EXECUTOU');
```
Cole aqui o resultado (tabela + RPC) para eu registrar no plano mestre.
