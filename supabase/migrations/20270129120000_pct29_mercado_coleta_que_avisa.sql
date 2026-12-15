-- =====================================================================
-- PCT-29 (MER-05): a coleta que não trouxe a cotação do dia avisa no mesmo dia
--
--  1. market_feriados: dias sem cotação (nacionais + dias em que o mercado não abre), 2026 a 2035;
--  2. mercado_dia_util_esperado(): até 18h30 de Brasília vale o dia útil anterior; depois, o de hoje;
--  3. market_import_logs guarda os indicadores atrasados e o dia que se esperava;
--  4. market_ultima_coleta() devolve também a data mais recente por indicador (telas do cliente);
--  5. mercado_saude_coleta(): visão do SAAS_ADMIN (sino e painel), calculada contra o calendário, então
--     avisa mesmo se o agendador parar e não houver execução nenhuma registrada;
--  6. a 1ª coleta passa de 18h00 para 18h45: às 18h00 o CEPEA ainda devolvia a cotação da véspera.
-- =====================================================================

CREATE TABLE IF NOT EXISTS public.market_feriados (
    data  date PRIMARY KEY,
    nome  text NOT NULL
);
ALTER TABLE public.market_feriados ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS market_feriados_leitura ON public.market_feriados;
CREATE POLICY market_feriados_leitura ON public.market_feriados FOR SELECT TO authenticated USING (true);
DROP POLICY IF EXISTS market_feriados_saas_admin ON public.market_feriados;
CREATE POLICY market_feriados_saas_admin ON public.market_feriados FOR ALL TO authenticated
    USING ((SELECT auth_helpers.is_saas_admin())) WITH CHECK ((SELECT auth_helpers.is_saas_admin()));
REVOKE ALL ON public.market_feriados FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.market_feriados TO authenticated;
GRANT ALL ON public.market_feriados TO service_role;

DO $$
DECLARE
    y int; a int; b int; c int; d int; e int; f int; g int; h int; i int; k int; l int; m int; n int;
    v_pascoa date;
BEGIN
    FOR y IN 2026..2035 LOOP
        -- domingo de Páscoa (calendário gregoriano)
        a := y % 19; b := y / 100; c := y % 100; d := b / 4; e := b % 4; f := (b + 8) / 25;
        g := (b - f + 1) / 3; h := (19 * a + b - d - g + 15) % 30; i := c / 4; k := c % 4;
        l := (32 + 2 * e + 2 * i - h - k) % 7; m := (a + 11 * h + 22 * l) / 451;
        n := h + l - 7 * m + 114;
        v_pascoa := make_date(y, n / 31, n % 31 + 1);
        INSERT INTO public.market_feriados (data, nome) VALUES
            (make_date(y, 1, 1),   'Confraternização Universal'),
            (v_pascoa - 48,        'Carnaval (segunda-feira)'),
            (v_pascoa - 47,        'Carnaval (terça-feira)'),
            (v_pascoa - 2,         'Sexta-feira Santa'),
            (make_date(y, 4, 21),  'Tiradentes'),
            (make_date(y, 5, 1),   'Dia do Trabalho'),
            (v_pascoa + 60,        'Corpus Christi'),
            (make_date(y, 9, 7),   'Independência'),
            (make_date(y, 10, 12), 'Nossa Senhora Aparecida'),
            (make_date(y, 11, 2),  'Finados'),
            (make_date(y, 11, 15), 'Proclamação da República'),
            (make_date(y, 11, 20), 'Consciência Negra'),
            (make_date(y, 12, 24), 'Véspera de Natal (sem mercado)'),
            (make_date(y, 12, 25), 'Natal'),
            (make_date(y, 12, 31), 'Véspera de Ano-Novo (sem mercado)')
        ON CONFLICT (data) DO NOTHING;
    END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.mercado_dia_util_esperado(p_agora timestamptz DEFAULT now())
RETURNS date
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
    SELECT max(g.d)::date
      FROM (SELECT (p_agora AT TIME ZONE 'America/Sao_Paulo') AS br) t
     CROSS JOIN LATERAL generate_series((t.br::date - 15)::timestamp, t.br::date::timestamp, interval '1 day') g(d)
     WHERE extract(isodow FROM g.d) < 6
       AND NOT EXISTS (SELECT 1 FROM market_feriados f WHERE f.data = g.d::date)
       AND (g.d::date < t.br::date OR t.br::time >= time '18:30')
$$;
REVOKE ALL ON FUNCTION public.mercado_dia_util_esperado(timestamptz) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mercado_dia_util_esperado(timestamptz) TO authenticated, service_role;

ALTER TABLE public.market_import_logs
    ADD COLUMN IF NOT EXISTS indicators_stale  integer DEFAULT 0,
    ADD COLUMN IF NOT EXISTS dia_util_esperado date;

-- muda o retorno: precisa recriar (as 4 primeiras colunas continuam iguais para quem já usa)
DROP FUNCTION IF EXISTS public.market_ultima_coleta();
CREATE FUNCTION public.market_ultima_coleta()
RETURNS TABLE (executed_at timestamptz, status text, indicators_ok integer, indicators_failed integer,
               indicators_stale integer, dia_util_esperado date, datas jsonb, coleta_ativa boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
    SELECT l.executed_at, l.status, l.indicators_ok, l.indicators_failed, l.indicators_stale,
           mercado_dia_util_esperado(),
           (SELECT jsonb_object_agg(i.ind, (SELECT max(q.date) FROM market_quotes q WHERE q.indicator = i.ind))
              FROM unnest(ARRAY['boi_gordo_cepea', 'bezerro_ms_cepea', 'bezerro_sp_cepea', 'milho_cepea']) i(ind)),
           fn_mercado_coleta_ativa()
      FROM (SELECT 1) um
      LEFT JOIN LATERAL (SELECT x.* FROM market_import_logs x
                          WHERE x.job_name = 'cepea-widget-scraper' ORDER BY x.executed_at DESC LIMIT 1) l ON true
$$;
REVOKE ALL ON FUNCTION public.market_ultima_coleta() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.market_ultima_coleta() TO authenticated;

CREATE OR REPLACE FUNCTION public.mercado_saude_coleta()
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    -- a última repescagem é às 23h; às 23h15 o dia já deveria estar no banco (18h30 + 4h45)
    v_dia    date := mercado_dia_util_esperado(now() - interval '4 hours 45 minutes');
    v_falta  text[];
    v_falhas int;
    f        mercado_fonte%ROWTYPE;
BEGIN
    IF NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: só a administração da plataforma vê a coleta.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO f FROM mercado_fonte WHERE id;
    SELECT array_agg(i.ind ORDER BY i.ind) INTO v_falta
      FROM unnest(ARRAY['boi_gordo_cepea', 'bezerro_ms_cepea', 'bezerro_sp_cepea', 'milho_cepea']) i(ind)
     WHERE NOT EXISTS (SELECT 1 FROM market_quotes q WHERE q.indicator = i.ind AND q.date >= v_dia);
    -- execuções seguidas sem sucesso, da mais recente para trás
    SELECT count(*) INTO v_falhas
      FROM market_import_logs l
     WHERE l.job_name = 'cepea-widget-scraper' AND l.status IN ('stale', 'error')
       AND l.executed_at > COALESCE((SELECT max(b.executed_at) FROM market_import_logs b
                                      WHERE b.job_name = 'cepea-widget-scraper' AND b.status NOT IN ('stale', 'error')), '-infinity');
    RETURN jsonb_build_object(
        'coleta_ativa', f.coleta_ativa, 'rotulo', f.rotulo,
        'licenca_numero', f.licenca_numero, 'licenca_validade', f.licenca_validade,
        'dia_cobrado', v_dia, 'faltando', COALESCE(to_jsonb(v_falta), '[]'::jsonb), 'falhas_seguidas', v_falhas,
        'avisar', f.coleta_ativa AND (v_falta IS NOT NULL OR v_falhas >= 2),
        'ultimas', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                         'executed_at', u.executed_at, 'status', u.status, 'ok', u.indicators_ok,
                         'falhas', u.indicators_failed, 'atrasados', u.indicators_stale, 'erro', u.error_message)
                         ORDER BY u.executed_at DESC)
                      FROM (SELECT * FROM market_import_logs x WHERE x.job_name = 'cepea-widget-scraper'
                             ORDER BY x.executed_at DESC LIMIT 6) u), '[]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION public.mercado_saude_coleta() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mercado_saude_coleta() TO authenticated;

SELECT cron.alter_job(job_id := j.jobid, schedule := '45 21 * * 1-5')
  FROM cron.job j WHERE j.jobname = 'cepea-diario';
