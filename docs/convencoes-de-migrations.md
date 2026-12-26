# Convenções de migrations de funções (INT-29 / PCT-40)

## A regra

**Nunca altere uma função do banco por substituição de texto.** Isto é proibido, no banco e em migration:

```sql
-- PROIBIDO
v_def := replace(pg_get_functiondef(oid), 'texto antigo', 'texto novo');
execute v_def;
```

Também é proibido alterar a função direto no banco (SQL Editor, `supabase db query`) sem migration correspondente.

**Sempre recrie a função POR INTEIRO**, a partir da **definição viva**, com um `CREATE OR REPLACE FUNCTION` completo na migration, e proteja com uma **guarda de md5**.

## Por quê

A substituição de texto não deixa rastro no repositório: o arquivo da migration só tem o `replace`, nunca o corpo resultante. Em 8/12/2026 o banco tinha 53 assinaturas com corpo diferente do último `CREATE` do repo e 8 que só existiam no banco (relatório `docs/revisao/auditoria-2026-12-08/INT-29-linha-de-base-funcoes.md`). Quem lia o repo via um corpo que não roda mais, e quem recriava a função "a partir do repo" desfazia correções.

## Como fazer (passo a passo)

1. **Leia a definição viva**, não o arquivo do repo:
   ```sql
   select pg_get_functiondef('public.minha_funcao(uuid, date)'::regprocedure);
   select md5(pg_get_functiondef('public.minha_funcao(uuid, date)'::regprocedure));  -- anote
   ```
2. Escreva na migration o `CREATE OR REPLACE FUNCTION` **inteiro** (cabeçalho, `SECURITY`, `SET search_path`, corpo) com a sua alteração.
3. Comece a migration com a **guarda md5**, que aborta se alguém mexeu na função depois da sua leitura:
   ```sql
   do $guarda$
   begin
     if md5(pg_get_functiondef('public.minha_funcao(uuid, date)'::regprocedure)) <> '<md5 anotado no passo 1>' then
       raise exception 'public.minha_funcao mudou desde a leitura; releia a definição viva e refaça a migration';
     end if;
   end
   $guarda$;
   ```
   (Modelo pronto: as migrations `*_pct40_linha_de_base_funcoes_p*.sql`, que guardam todas as funções de uma vez.)
4. **Permissões:** `CREATE OR REPLACE` preserva as ACLs existentes. Para função **nova**, declare tudo explicitamente e conceda só o necessário: `revoke all on function ... from public, anon;` e `grant execute ... to authenticated` (ou `service_role`). **`anon` só em `check_ip_banned`, `fn_saas_campanha_publica` (preço de campanha na landing, concedido de propósito na migration 20270405100000), `get_cotacoes_publicas` e `register_new_tenant`** (regra do PCT-40; as demais com `EXECUTE` para `anon` hoje vêm do default do Postgres para `PUBLIC` e estão listadas no relatório do INT-29 como pendência de endurecimento).
5. **Ensaie** em transação com rollback antes de pedir a aplicação (conte os `RAISE EXCEPTION` do arquivo antes de rodar). Modelo: `scripts/sql/ensaio-linha-de-base-funcoes.template.sql`.
6. Depois de aplicar, rode `node scripts/verificar-funcoes-repo-banco.cjs`: tem que dar **0 divergências**.

## Verificação automática

- `node scripts/comparar-funcoes-repo-banco.cjs` — lista as funções `public` cujo corpo vivo difere do último `CREATE` em `supabase/migrations` (por **nome + número de parâmetros**, então sobrecargas são tratadas separadamente) e as que só existem no banco. Sai com código 1 se houver qualquer uma.
- `node scripts/verificar-funcoes-repo-banco.cjs` — roda o comparador **e** recusa migrations novas (prefixo maior que a linha de base de 2027-04-02) que reescrevam função por `replace(pg_get_functiondef(...))` sem guarda md5. Use no fechamento de cada pacote que mexe em função, e depois de cada aplicação de migration. Precisa de `npx supabase db query --linked`; não precisa de `npm install`.
- `node scripts/gerar-linha-de-base-funcoes.cjs --prefixo <AAAAMMDDhhmmss> --partes N --relatorio <arquivo.md>` — se um dia aparecer divergência de novo (alguém alterou direto no banco), gera nova linha de base com o corpo vivo + guarda md5. Só lê o banco; **quem aplica é o dono**.

## Leitura rápida: permissão uma vez por consulta

Política de leitura (`for select` ou `for all`) chama a função de sessão **dentro de `(select ...)`**:

```sql
-- certo: o banco resolve uma vez e reaproveita
using (tenant_id = (select auth_helpers.get_auth_tenant()) or (select auth_helpers.is_saas_admin()))
-- errado: consulta o perfil do usuário em cada linha lida
using (tenant_id = auth_helpers.get_auth_tenant() or auth_helpers.is_saas_admin())
```

Vale para `get_auth_tenant`, `is_saas_admin`, `get_tenant_efetivo`, `auth.uid`, `fn_pode_modulo`, `fn_pode_ler_modulo_ou_tela` e `fn_pode_ler_estoque`. Função que recebe coluna da linha não entra.

Medido em 24/12/2026 com 508 animais: contar as 162 tabelas como administrador da fazenda caiu de 20,4 s para 0,7 s, com o mesmo resultado (migration `20270506100000`).

**Exceção ao `SET search_path`:** `fn_gmd_pares` e `fn_gmd_animais` não têm a cláusula, de propósito. Com ela o Postgres não embute a função na consulta e `vw_animais_metricas_dashboard` refaz as permissões para cada animal. Isso só é seguro porque as duas são `SECURITY INVOKER` e escrevem `public.` em toda tabela. Função `SECURITY DEFINER` continua com `SET search_path` obrigatório.

Trava: `src/__tests__/unit/leituraRapidaPorPolitica.test.ts`.

## O que o comparador ignora

Comentários, espaços, aspas, `public.` e maiúsculas/minúsculas. O cabeçalho (ordem de `LANGUAGE`/`SECURITY`/`SET`) é reescrito pelo banco e não entra na comparação; mudança só de cabeçalho (ex.: `SECURITY DEFINER`, `search_path`) **não** é detectada, por isso a guarda md5 compara `pg_get_functiondef` inteiro.

## Funções novas e `anon`

No Supabase, toda função criada em `public` nasce com `EXECUTE` para `PUBLIC` **e** `anon` (privilégios padrão). Em função nova, termine a migration com `revoke all on function public.x(...) from public, anon;` e dê `grant execute ... to authenticated` (ou `service_role`) só se for chamada por eles. Só `check_ip_banned`, `fn_saas_campanha_publica`, `get_cotacoes_publicas` e `register_new_tenant` são públicas. Verificação: `node scripts/verificar-anon-execute.cjs` (falha se houver outra com `EXECUTE` para `anon`).
