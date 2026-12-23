-- Lote 9: G-07 (recorrência também no Contas a Receber) e G-05 (código fixo da conta no LCDPR, registro 0050).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270424700000_recorrencia_receber_e_codigo_conta_lcdpr.sql
-- NUNCA usar db push.
ALTER TABLE public.contas_recorrentes ADD COLUMN IF NOT EXISTS tipo text NOT NULL DEFAULT 'PAGAR'
  CHECK (tipo IN ('PAGAR', 'RECEBER'));
ALTER TABLE public.contas_receber ADD COLUMN IF NOT EXISTS recorrencia_id uuid
  REFERENCES public.contas_recorrentes(id) ON DELETE SET NULL;
ALTER TABLE public.contas_receber ADD COLUMN IF NOT EXISTS recorrencia_data date;
CREATE UNIQUE INDEX IF NOT EXISTS contas_receber_recorrencia_uq
  ON public.contas_receber (recorrencia_id, recorrencia_data) WHERE recorrencia_id IS NOT NULL;

DO $m$
DECLARE d text; antes text;
BEGIN
  d := replace(pg_get_functiondef('public.fn_recorrencias_gerar'::regproc), E'\r', '');
  IF d NOT LIKE '%r.tipo = ''RECEBER''%' THEN
    antes := d;
    d := replace(d, '                INSERT INTO public.contas_pagar (', '                IF r.tipo = ''RECEBER'' THEN
                  INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, categoria_id, descricao, valor_total,
                         data_vencimento, data_emissao, status, metodo_recebimento, centro_custo, recorrencia_id, recorrencia_data)
                  VALUES (r.tenant_id, r.fazenda_id, r.fornecedor_id, r.categoria_id,
                          left(r.descricao, 185) || '' ('' || to_char(v_data, CASE WHEN r.unidade = ''MES'' THEN ''MM/YYYY'' ELSE ''DD/MM/YYYY'' END) || '')'',
                          v_valor, v_data, v_data, ''PENDENTE'', r.metodo_pagamento, r.centro_custo, r.id, v_data)
                  ON CONFLICT (recorrencia_id, recorrencia_data) WHERE recorrencia_id IS NOT NULL DO NOTHING;
                ELSE
                INSERT INTO public.contas_pagar (');
    d := replace(d, 'ON CONFLICT (recorrencia_id, recorrencia_data) WHERE recorrencia_id IS NOT NULL DO NOTHING;
            EXCEPTION', 'ON CONFLICT (recorrencia_id, recorrencia_data) WHERE recorrencia_id IS NOT NULL DO NOTHING;
                END IF;
            EXCEPTION');
    IF d = antes OR d NOT LIKE '%END IF;
            EXCEPTION%' THEN RAISE EXCEPTION 'gerador não encontrado'; END IF;
    EXECUTE d;
  END IF;

  d := replace(pg_get_functiondef('public.financeiro_salvar_recorrencia'::regproc), E'\r', '');
  IF d NOT LIKE '%COALESCE(v.tipo%' THEN
    antes := d;
    d := replace(d, 'metodo_pagamento, centro_custo, unidade, intervalo, inicio, fim, reajuste_pct, reajuste_meses)',
                    'metodo_pagamento, centro_custo, unidade, intervalo, inicio, fim, reajuste_pct, reajuste_meses, tipo)');
    d := replace(d, 'COALESCE(v.reajuste_pct, 0), COALESCE(v.reajuste_meses, 12))
        RETURNING', 'COALESCE(v.reajuste_pct, 0), COALESCE(v.reajuste_meses, 12), COALESCE(v.tipo, ''PAGAR''))
        RETURNING');
    IF d = antes OR d NOT LIKE '%COALESCE(v.tipo%' THEN RAISE EXCEPTION 'salvar não encontrado'; END IF;
    EXECUTE d;
  END IF;
END $m$;

ALTER TABLE public.contas_bancarias ADD COLUMN IF NOT EXISTS lcdpr_cod_conta integer;
CREATE OR REPLACE FUNCTION public.fn_conta_codigo_lcdpr() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
BEGIN
  IF NEW.lcdpr_cod_conta IS NULL THEN
    PERFORM pg_advisory_xact_lock(hashtextextended('lcdpr_conta' || NEW.tenant_id::text, 0));
    SELECT COALESCE(max(lcdpr_cod_conta), 0) + 1 INTO NEW.lcdpr_cod_conta
      FROM public.contas_bancarias WHERE tenant_id = NEW.tenant_id;
  END IF;
  RETURN NEW;
END $fn$;
DROP TRIGGER IF EXISTS zz_conta_codigo_lcdpr ON public.contas_bancarias;
CREATE TRIGGER zz_conta_codigo_lcdpr BEFORE INSERT ON public.contas_bancarias
  FOR EACH ROW EXECUTE FUNCTION public.fn_conta_codigo_lcdpr();
UPDATE public.contas_bancarias c SET lcdpr_cod_conta = x.n
  FROM (SELECT id, row_number() OVER (PARTITION BY tenant_id ORDER BY created_at, id) AS n FROM public.contas_bancarias) x
 WHERE x.id = c.id AND c.lcdpr_cod_conta IS NULL;
