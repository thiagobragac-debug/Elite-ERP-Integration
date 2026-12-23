-- Lote 9 da análise de 22/12/2026 (H-02).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270424300000_mercado_preco_praca_padrao.sql
-- NUNCA usar db push.

-- O preço da praça usa só oferta de boi comum (China/outro padrão é prêmio), soma a bonificação e
-- prefere as ofertas livres de retenção; sem nenhuma livre, usa as demais.
DO $m$
DECLARE d text := replace(pg_get_functiondef('public.fn_preco_boi_praca'::regproc), E'\r', ''); antes text;
BEGIN
  IF d LIKE '%/*praca-padrao*/%' THEN RETURN; END IF;
  antes := d;
  d := replace(d, 'round(avg(o.preco / power(1 + v_taxa / 100, o.prazo_dias / 30.0)), 2)',
                  'round(avg((o.preco + COALESCE(o.bonificacao, 0)) / power(1 + v_taxa / 100, o.prazo_dias / 30.0)), 2)');
  IF d = antes THEN RAISE EXCEPTION 'média não encontrada'; END IF;
  antes := d;
  d := replace(d, 'AND COALESCE(o.validade, o.data_oferta + 15) >= v_hoje', 'AND COALESCE(o.validade, o.data_oferta + 15) >= v_hoje
           /*praca-padrao*/
           AND COALESCE(o.padrao, ''COMUM'') = ''COMUM''
           AND (o.livre_de_retencao IS NOT FALSE OR NOT EXISTS (
                 SELECT 1 FROM market_ofertas l WHERE l.tenant_id = p_tenant_id AND l.categoria = ''BOI_GORDO'' AND l.unidade = ''R$/@''
                    AND l.livre_de_retencao IS NOT FALSE AND COALESCE(l.padrao, ''COMUM'') = ''COMUM''
                    AND l.data_oferta <= v_hoje AND COALESCE(l.validade, l.data_oferta + 15) >= v_hoje
                    AND fn_mercado_norm_praca(l.praca) IN (fn_mercado_norm_praca(v_praca),
                                                           fn_mercado_norm_praca(v_praca || '' '' || COALESCE(v_uf, '''')))))');
  IF d = antes THEN RAISE EXCEPTION 'filtro não encontrado'; END IF;
  EXECUTE d;
END $m$;
