-- PCT-12 (NUT-03 e VIVO-01): conversão alimentar (CA), consumo de matéria seca e suplemento a pasto.
-- Antes a tela somava sal mineral com dieta total e comparava 1 dia de trato com o ganho de 30 dias ("0,16 : 1 Excelente").
--
-- Regras:
--  * "Dieta total" = dieta do tipo Total Mix, ou qualquer outra (menos Sal Mineral) fornecida na fase CONFINAMENTO.
--    Todo o resto é suplemento a pasto e fica fora da CA e do consumo de MS.
--  * CA por animal, entre a 1ª e a última pesagem dos últimos 90 dias, com intervalo de 21 dias ou mais e dieta total em
--    80% ou mais dos dias do intervalo. CA = soma da MS consumida ÷ soma do ganho (quem perdeu peso entra na conta).
--    O dia da última pesagem não entra: o trato desse dia ainda não virou peso. Assim, 30 dias a 9 kg e ganho de 1,2 = 7,5.
--  * Variação de peso acima de 3 kg/dia é erro de pesagem (mesmo limite de utils/zootecnia.ts) e não entra.
--  * MS = kg × % de MS da dieta (88% quando não informado) × parte do trato que não sobrou no cocho.
--  * Consumo de MS: últimos 30 dias, por animal-dia tratado.
--  * Suplemento: sal é posto no cocho de vez em quando e dura dias. Por animal: kg fornecidos antes do último
--    abastecimento ÷ dias entre o primeiro e o último. Com um dia só de abastecimento não há base.
-- Só leitura. Não grava nada.

CREATE OR REPLACE FUNCTION public.get_nutricao_indicadores(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    c_janela_ca     constant int     := 90;
    c_intervalo_min constant int     := 21;
    c_cobertura_min constant numeric := 0.8;
    c_gmd_max       constant numeric := 3;
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
    v_res  jsonb;
BEGIN
    /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a nutrição.' USING ERRCODE = '42501';
    END IF;

    WITH linhas AS (
        SELECT n.animal_id, n.data_consumo AS dia, n.dieta_id,
               n.quantidade_kg AS kg,
               n.quantidade_kg * COALESCE(NULLIF(d.percentual_ms, 0), 88) / 100.0
                 * CASE WHEN t.fornecido_kg > 0 THEN GREATEST(0, 1 - COALESCE(t.sobra_kg, 0) / t.fornecido_kg) ELSE 1 END AS ms,
               COALESCE(d.tipo = 'Total Mix'
                        OR (upper(n.fase) = 'CONFINAMENTO' AND d.tipo IS DISTINCT FROM 'Sal Mineral'), false) AS total,
               d.tipo, d.consumo_esperado
          FROM nutricao_animais n
          LEFT JOIN dietas d ON d.id = n.dieta_id
          LEFT JOIN tratos t ON t.id = n.trato_id
         WHERE n.tenant_id = p_tenant_id
           AND (p_fazenda_id IS NULL OR n.fazenda_id = p_fazenda_id)
           AND n.animal_id IS NOT NULL
           AND n.quantidade_kg > 0
           AND n.data_consumo > v_hoje - c_janela_ca AND n.data_consumo <= v_hoje
    ), por_dia AS (
        SELECT animal_id, dia, sum(ms) AS ms FROM linhas WHERE total GROUP BY 1, 2
    ), pesos AS (
        SELECT p.animal_id,
               (array_agg(p.peso ORDER BY p.data_pesagem, p.created_at))[1]           AS peso_ini,
               (array_agg(p.peso ORDER BY p.data_pesagem DESC, p.created_at DESC))[1] AS peso_fim,
               min(p.data_pesagem) AS ini, max(p.data_pesagem) AS fim
          FROM pesagens p
          JOIN animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL AND p.peso > 0
           AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
           AND p.data_pesagem > v_hoje - c_janela_ca AND p.data_pesagem <= v_hoje
           AND p.animal_id IN (SELECT animal_id FROM por_dia)
         GROUP BY p.animal_id
    ), pares AS (
        SELECT w.animal_id, w.fim - w.ini AS dias, w.peso_fim - w.peso_ini AS ganho,
               COALESCE(c.ms, 0) AS ms, COALESCE(c.dias_trato, 0) AS dias_trato
          FROM pesos w
          LEFT JOIN LATERAL (SELECT sum(x.ms) AS ms, count(*) AS dias_trato FROM por_dia x
                              WHERE x.animal_id = w.animal_id AND x.dia >= w.ini AND x.dia < w.fim) c ON true
         WHERE w.fim > w.ini
    ), base AS (
        SELECT * FROM pares
         WHERE dias >= c_intervalo_min
           AND dias_trato >= c_cobertura_min * dias
           AND abs(ganho / dias) <= c_gmd_max
    ), consumo AS (
        SELECT sum(ms) AS ms, count(*) AS animal_dias, count(DISTINCT animal_id) AS animais, count(DISTINCT dia) AS dias
          FROM por_dia WHERE dia > v_hoje - 30
    ), sup_dia AS (
        SELECT animal_id, dia, sum(kg) AS kg FROM linhas WHERE NOT total GROUP BY 1, 2
    ), sup_animal AS (
        SELECT s.animal_id, max(s.dia) - min(s.dia) AS dias,
               sum(s.kg) FILTER (WHERE s.dia < u.ultimo) AS kg
          FROM sup_dia s
          JOIN (SELECT animal_id, max(dia) AS ultimo FROM sup_dia GROUP BY 1) u USING (animal_id)
         GROUP BY s.animal_id
    ), sup AS (
        SELECT count(*) AS animais, count(*) FILTER (WHERE dias > 0) AS com_base,
               sum(kg) FILTER (WHERE dias > 0) AS kg, sum(dias) FILTER (WHERE dias > 0) AS animal_dias
          FROM sup_animal
    ), sal AS (
        -- consumo esperado em g/cab/dia só existe na dieta Sal Mineral (nas outras é % do peso vivo)
        SELECT bool_and(tipo = 'Sal Mineral') AS so_sal,
               sum(consumo_esperado * kg) FILTER (WHERE consumo_esperado > 0)
                 / NULLIF(sum(kg) FILTER (WHERE consumo_esperado > 0), 0) AS esperado
          FROM linhas WHERE NOT total
    )
    SELECT jsonb_build_object(
        'ca', (SELECT CASE WHEN sum(ganho) > 0 THEN round(sum(ms) / sum(ganho), 2) END FROM base),
        'ca_animais', (SELECT count(*) FROM base),
        'ca_ms_kg', (SELECT round(COALESCE(sum(ms), 0), 1) FROM base),
        'ca_ganho_kg', (SELECT round(COALESCE(sum(ganho), 0), 1) FROM base),
        -- para explicar o "sem base": quem tem duas pesagens e o melhor caso encontrado
        'ca_pares', (SELECT count(*) FROM pares),
        'ca_melhor_intervalo', (SELECT max(dias) FROM pares),
        'ca_melhor_dias_trato', (SELECT max(dias_trato) FROM pares WHERE dias = (SELECT max(dias) FROM pares)),
        'ca_dias_trato', (SELECT count(DISTINCT dia) FROM por_dia),
        'ca_intervalo_minimo', c_intervalo_min,
        'ca_cobertura_minima_pct', c_cobertura_min * 100,
        'ca_janela_dias', c_janela_ca,
        'consumo_ms_cab_dia', (SELECT round(ms / NULLIF(animal_dias, 0), 2) FROM consumo),
        'consumo_animais', (SELECT animais FROM consumo),
        'consumo_dias', (SELECT dias FROM consumo),
        'suplemento_g_cab_dia', (SELECT round(kg / NULLIF(animal_dias, 0) * 1000, 0) FROM sup),
        'suplemento_animais', (SELECT animais FROM sup),
        'suplemento_animais_com_base', (SELECT com_base FROM sup),
        'suplemento_esperado_g', (SELECT CASE WHEN so_sal THEN round(esperado, 0) END FROM sal)
    ) INTO v_res;

    RETURN v_res;
END
$function$;

REVOKE ALL ON FUNCTION public.get_nutricao_indicadores(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_nutricao_indicadores(uuid, uuid) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
