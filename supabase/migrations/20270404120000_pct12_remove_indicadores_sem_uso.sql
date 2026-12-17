-- PCT-12 (opcional): remove 7 RPCs de indicador que nenhuma tela, função, visão, política, gatilho, job ou Edge Function usa.
-- Prova (16/12/2026): busca em src/, supabase/functions e scripts só acha os tipos gerados e cenários de teste; no banco,
-- nenhuma outra função, visão, política, gatilho, job ou dependência cita os nomes; em pg_stat_statements a contagem
-- de chamadas da API não mudou entre 15 e 16/12 (as de get_silo_autonomy e get_reproductive_stats são do app antigo).
-- Por que sair: várias mostram número errado se alguém voltar a usar (silo supõe 10 kg/cabeça/dia; reprodução procura
-- resultado = 'Positivo', que não existe; manutenção soma OS cancelada; suporte de pasto devolve NDVI fixo de 0,72).
-- Em uso no lugar: get_dashboard_silo, taxa de prenhez da tela de Reprodução, calculate_fleet_kpis, get_paddock_lotation_summary.
-- Guarda: só remove se o corpo vivo for o que foi conferido (md5). Sem CASCADE. Pode rodar de novo.
-- Para voltar: 20270402200000 e 20270402210000 (linha de base) e, para get_reproductive_stats, 20270401100000.
-- Depois desta, a 20270203100000 não pode ser reaplicada sozinha (ela exige que as 23 funções existam).

DO $$
DECLARE
  f record;
  v_md5 text;
BEGIN
  FOR f IN SELECT * FROM (VALUES
      ('public.get_silo_autonomy(uuid,uuid)',                '633c9b7aa09fe81b7f5825f17604bb65'),
      ('public.get_reproductive_stats(uuid,uuid)',           'dafc506dee807fe8b9b4745cf0ea7764'),
      ('public.get_average_weight_latest(uuid,uuid,integer)','77405110250237ac92bb5b8d208257da'),
      ('public.get_manutencao_stats(uuid,uuid)',             '476a50d03ac03dcbda3a2e6b2f98ed97'),
      ('public.get_company_global_metrics(uuid)',            'e311d4e6762d21e56e917910eb5cee9b'),
      ('public.get_paddock_support_capacity(uuid,uuid)',     'df57e77fa8acc3fc81293077abd865af'),
      ('public.get_ia_monte_carlo_projection(uuid,uuid)',    'fc7e36d45ad228d484fab5c352156ac9')
    ) AS t(assinatura, md5)
  LOOP
    SELECT md5(p.prosrc) INTO v_md5 FROM pg_proc p WHERE p.oid = to_regprocedure(f.assinatura);
    IF v_md5 IS NULL THEN
      CONTINUE;
    ELSIF v_md5 <> f.md5 THEN
      RAISE EXCEPTION 'PCT-12: % mudou no banco (md5 %); confira antes de remover.', f.assinatura, v_md5;
    END IF;
    EXECUTE 'DROP FUNCTION ' || f.assinatura;
  END LOOP;
END $$;

NOTIFY pgrst, 'reload schema';
