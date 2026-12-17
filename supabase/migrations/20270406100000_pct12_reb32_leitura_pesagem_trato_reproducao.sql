-- PCT-12 / REB-32, etapa 1 (pedido do dono em 17/12/2026): pesagens, nutricao_animais e eventos_reprodutivos só são lidas
-- por quem tem leitura de Pecuária (o módulo ou alguma tela dele). Antes, qualquer login da empresa lia essas tabelas
-- direto pela API, mesmo sem ver o módulo no menu.
-- Como: política RESTRICTIVE só de SELECT. Ela SOMA uma exigência às que existem (empresa, fazenda do PCT-05, sessão de
-- suporte do PCT-03b) e não mexe nelas. Administrador, super admin, jobs, service_role e funções SECURITY DEFINER não mudam:
-- DRE, custo, margem do romaneio, resultado do lote e ponto de equilíbrio seguem com o mesmo número para quem só tem
-- Financeiro, Vendas ou Mercado (provado em supabase/tests/cenario_pct12_reb32_leitura.sql).
-- O que muda na tela: quem não tem Pecuária deixa de receber "nova pesagem" no sino.
-- Etapa 2 (tabela animais) fica para depois: Financeiro, Vendas, Frota e Mercado leem essa tabela.
-- Pode rodar de novo. Para voltar: DROP POLICY leitura_pecuaria ON public.<tabela>.

DO $$
DECLARE
  v_tab text;
BEGIN
  FOREACH v_tab IN ARRAY ARRAY['pesagens', 'nutricao_animais', 'eventos_reprodutivos'] LOOP
    IF NOT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = format('public.%I', v_tab)::regclass) THEN
      RAISE EXCEPTION 'REB-32: % está sem RLS; a política não teria efeito.', v_tab;
    END IF;
    EXECUTE format('DROP POLICY IF EXISTS leitura_pecuaria ON public.%I', v_tab);
    -- (SELECT ...) faz o Postgres avaliar a permissão uma vez por consulta, não por linha
    EXECUTE format('CREATE POLICY leitura_pecuaria ON public.%I AS RESTRICTIVE FOR SELECT TO authenticated
                      USING ((SELECT public.fn_pode_ler_modulo_ou_tela(''bovinocultura'')))', v_tab);
  END LOOP;
END $$;
