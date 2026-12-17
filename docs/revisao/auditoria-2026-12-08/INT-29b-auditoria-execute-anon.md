# INT-29b / PCT-40b — auditoria de EXECUTE para `anon` (somente leitura; proposta NÃO aplicada)

Banco vivo em 16/12/2026: **195** funções de `public` com `EXECUTE` efetivo para `anon` (`has_function_privilege`). Em todas as 195 a ACL traz `anon=X` **explícito** (privilégio padrão do Supabase) e em 194 também `=X` (PUBLIC). Todas já têm `authenticated` e `service_role` explícitos. Por isso o `REVOKE ... FROM PUBLIC, anon` não tira acesso de logado nem do backend.

## Classificação

| Grupo                                  | Qtde | Observação                                                                                                                                                                                                                                                                                                                                                                                                                             |
| -------------------------------------- | ---- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Funções de gatilho (`RETURNS trigger`) | 141  | O `EXECUTE` não é checado quando o gatilho dispara (só no `CREATE TRIGGER`). Não podem ser chamadas como RPC. Revogar é inócuo.                                                                                                                                                                                                                                                                                                        |
| Comuns, `SECURITY INVOKER`             | 51   | Rodam com os direitos de quem chama; para `anon` a RLS barra. Ainda assim expostas como RPC (`/rest/v1/rpc/...`): 34 são helpers puros (sem tabela com RLS citada no corpo) (sem tabela), o resto lê/escreve tabelas com RLS (`criar_pedido_venda`, `atualizar_pedido_venda`, `apply_health_protocol`, `sanidade_*`, `fn_conferir_nota_pedido`, `rpc_conferir_nota_pedido`, `fn_animais_do_lote_em`, `validar_cliente_para_venda`...). |
| Comuns, `SECURITY DEFINER`             | 3    | `check_ip_banned`, `get_cotacoes_publicas`, `register_new_tenant`: **as únicas realmente públicas** (usadas antes do login e na landing: `useSecurityEnforcer.tsx`, `useLandingPageData.tsx`, `AuthContext.tsx`). Mantidas.                                                                                                                                                                                                            |

Tabela completa (por função: DEFINER/INVOKER, gatilho, dependências em política/default/check/view, tabelas com RLS citadas no corpo): rode `node scripts/gerar-revoke-anon-funcoes.cjs` e a consulta no cabeçalho do script; a lista a revogar está na migration proposta.

## Riscos checados antes de propor

- **Políticas RLS / defaults:** 0 funções da lista são usadas em política ou `DEFAULT` de coluna (`pg_depend`).
- **CHECK:** 1 (`coordenadas_validas`). A restrição roda com o papel de quem grava; `authenticated`/`service_role` mantêm o `EXECUTE`; `anon` não escreve.
- **Views:** 6 funções (`fn_maquina_usa_km`, `fn_frota_*`, `fn_pecuaria_parametro`, `fn_titulo_competencia`). View comum executa a função com os direitos do dono; as views só são lidas por logado. `authenticated` mantém o `EXECUTE`.
- **Uso no código:** das 51 comuns que seriam revogadas, 4 são chamadas por `.rpc()` no front/edge, todas em telas logadas (`criar_pedido_venda`, `atualizar_pedido_venda`, `apply_health_protocol`, `sanidade_indicadores_lote`). As 3 pré-login ficam. Funções DEFINER que chamam helpers rodam como dono, não são afetadas.

## Proposta (não aplicada)

`supabase/migrations/20270402300000_pct40b_revoga_execute_anon_funcoes.sql`: 192 × `revoke all on function ... from public, anon;`. Mantém anon só nas 3.

**Ensaio em BEGIN/ROLLBACK (banco vivo, 16/12/2026)** — um único `RAISE EXCEPTION` incondicional, sem COMMIT:

```
funcoes=706 anon_antes=195 anon_depois=3 anon_restantes=[check_ip_banned,get_cotacoes_publicas,register_new_tenant] authenticated_mudou=0 service_role_mudou=0 md5_mudou=0
```

Modelo do ensaio: `scripts/sql/ensaio-revoke-anon.template.sql`.

## Recomendações adicionais (decisão do dono)

1. **Privilégios padrão:** funções futuras voltam a nascer com `anon`/`PUBLIC`. Opção: `alter default privileges for role postgres in schema public revoke execute on functions from anon;` e, globalmente, `... for role postgres revoke execute on functions from public;` (afeta só funções criadas depois; não incluí na migration por ser mudança de regra do projeto).
2. **Guarda contínua:** `node scripts/verificar-anon-execute.cjs` falha se surgir outra função com `anon`. Rodar junto de `verificar-funcoes-repo-banco.cjs`.
3. **Rollback:** `grant execute on function public.x(...) to anon;` (e `PUBLIC` se necessário) por função.

## Atualização (17/12/2026): quarta função pública e 3 funções novas expostas

- `fn_saas_campanha_publica()` (preço de campanha na landing) tem `GRANT EXECUTE ... TO anon` **de propósito** (migration `20270405100000_pct02_pendencias_cancelamento_cupom_arquivos.sql`, linhas 835-836). É a 4ª função pública intencional, junto de `check_ip_banned`, `get_cotacoes_publicas` e `register_new_tenant`. O verificador e o gerador agora a tratam como permitida.
- Com o revoke das 192 já aplicado, 3 funções **criadas depois** por outros PCTs nasceram com o `EXECUTE` padrão para `anon`/`PUBLIC` (todas de gatilho, `fn_config_fiscal_valida_categorias`, `fn_market_oferta_parceiro_do_cliente`, `trg_hedge_volume_por_contratos`). Proposta: `20270408200000_pct40b_revoga_anon_funcoes_novas.sql` (NÃO aplicada). Ensaio em BEGIN/ROLLBACK: `funcoes=740 anon_antes=7 anon_depois=4 anon_restantes=[check_ip_banned,fn_saas_campanha_publica,get_cotacoes_publicas,register_new_tenant] authenticated_mudou=0 service_role_mudou=0 md5_mudou=0`.
- Recorrência: só some de vez com `alter default privileges ... revoke execute on functions from anon, public` (decisão do dono).
