# INT-29 / PCT-40 — linha de base das funções do banco

Captura: 2026-12-17 12:41 UTC, banco vivo (`public`, 750 funções). Gerado por `scripts/gerar-linha-de-base-funcoes.cjs`.

## Resumo

- **1** funções (por assinatura) com corpo vivo diferente do último CREATE em `supabase/migrations`: **1 de lógica**, **0 só de formatação/comentário/cast**.
- **0** assinaturas que só existem no banco (4 funções novas de nome + 4 sobrecargas `p_manter_pasto`).
- Total na linha de base: **1** (migrations `20270408400000_pct40_linha_de_base_funcoes_p1.sql`).
- 0 das 1 não têm **nenhum** CREATE em qualquer worktree/branch local: foram alteradas direto no banco (substituição de texto/aplicação sem arquivo). As demais já têm o corpo vivo em migration de branch ainda não mergeada (coluna Origem).
- **Contagem da auditoria (53 + 4)** era por *nome*: tratava sobrecargas como uma só. Por *assinatura* o número exato é 1 + 0. Saíram 4 falsos positivos de sobrecarga (`encerrar_ciclo_confinamento`, `clone_tenant_from_template`, `fn_pecuaria_parametro`, `fn_saida_e_descarte`: a sobrecarga viva bate com o repo) e entraram as sobrecargas novas `p_manter_pasto`.
- Critério de formatação: igual depois de remover comentários, espaços, aspas, `public.`, `pg_catalog.`, casts (`::tipo`), parênteses e pontuação. **Nenhuma** divergência caiu nessa classe: todas são mudança de lógica real (em geral guardas `auth_helpers.exige_fazenda/fazenda_efetiva`, `fn_pode_ler_modulo_ou_tela`, pasto, custo).

## Revisar (NÃO recriadas)

Nenhuma. A varredura heurística (relações e funções `fn_/rpc_/trg_/auth_helpers.` citadas no corpo e inexistentes no banco) não achou referência quebrada em nenhuma das funções da linha de base.

## Tabela

| Função | Classe | Parte | Último CREATE no repo | Origem do corpo vivo | Primeira diferença |
|---|---|---|---|---|---|
| `trg_historico_mov_data_valida()` | logica | p1 | `20270408130000_pct31_mov_lote_mes_fechado.sql` | `20270323120000_pct31_movimentacao_data_e_historico_imutavel.sql`, `20270401100000_pct38_fuso_e_definicao_de_rebanho.sql` (branch não mergeada) | repo: …'p0001'; end if; if auth.uid() is not null and exists (… \| vivo: …'p0001'; end if; return new; end;… |
