-- PCT-31 / REB-20, 21, 24, 25, 39: a view da lista de animais ganha, no FIM da lista de colunas, os dados de
-- saída (baixa_data, baixa_tipo, baixa_causa), a identificação oficial, a genealogia vinculada e a origem
-- (fornecedor/documento). Parte da definição VIVA (15/12/2026): só acrescenta colunas.
-- SEGURANÇA: a view era do dono (postgres, ignora RLS) e sem security_invoker, então qualquer usuário
-- autenticado podia ler os animais de OUTRO cliente consultando a view sem filtro de tenant (o filtro era só do
-- navegador). Com security_invoker = true a leitura passa pelas políticas de animais (tenant e fazendas
-- permitidas).
CREATE OR REPLACE VIEW public.vw_animais_metricas_dashboard AS
SELECT a.id,
    a.tenant_id,
    a.fazenda_id,
    a.brinco,
    a.raca,
    a.sexo,
    a.fase_atual,
    a.status,
    a.created_at,
    a.lote_id,
    a.peso_inicial,
    a.peso_atual,
    a.peso_objetivo,
    a.data_nascimento,
    a.pelagem,
    a.origem,
    a.mae_brinco,
    a.pai_brinco,
    a.valor_compra,
    a.categoria,
    a.finalidade,
    a.pasto_id,
    a.romaneio_id,
    a.brinco_eletronico,
    a.valor_venda,
    a.sanidade_ok,
    a.data_ultima_pesagem,
    a.deleted_at,
    COALESCE(EXTRACT(year FROM age(now(), a.data_nascimento::timestamp with time zone)) * 12::numeric + EXTRACT(month FROM age(now(), a.data_nascimento::timestamp with time zone)), 0::numeric)::integer AS computed_age_months,
    COALESCE(a.peso_atual, a.peso_inicial, 0::numeric) AS computed_weight,
    COALESCE(a.peso_atual, a.peso_inicial, 0::numeric) - COALESCE(a.peso_inicial, 0::numeric) AS computed_gain,
    ((now() AT TIME ZONE 'America/Sao_Paulo'::text)::date - COALESCE(a.data_entrada, lc.data_chegada, lc.data_compra,
        CASE
            WHEN a.origem::text ~~* 'nasc%'::text THEN a.data_nascimento
            ELSE NULL::date
        END, (a.created_at AT TIME ZONE 'America/Sao_Paulo'::text)::date))::numeric AS computed_days_on_farm,
    COALESCE(g.ganho_kg / NULLIF(g.dias, 0)::numeric, 0::numeric) AS computed_gmd,
    f.peso_meta_abate,
        CASE
            WHEN COALESCE(a.peso_atual, a.peso_inicial, 0::numeric) >= COALESCE(f.peso_meta_abate, 500::numeric) THEN 0::numeric
            WHEN (g.ganho_kg / NULLIF(g.dias, 0)::numeric) > 0::numeric THEN (COALESCE(f.peso_meta_abate, 500::numeric) - COALESCE(a.peso_atual, a.peso_inicial, 0::numeric)) / (g.ganho_kg / NULLIF(g.dias, 0)::numeric)
            ELSE NULL::numeric
        END AS computed_dias_abate,
        CASE
            WHEN COALESCE(a.peso_atual, a.peso_inicial, 0::numeric) >= COALESCE(f.peso_meta_abate, 500::numeric) THEN CURRENT_DATE
            WHEN (g.ganho_kg / NULLIF(g.dias, 0)::numeric) > 0::numeric THEN CURRENT_DATE + ((COALESCE(f.peso_meta_abate, 500::numeric) - COALESCE(a.peso_atual, a.peso_inicial, 0::numeric)) / (g.ganho_kg / NULLIF(g.dias, 0)::numeric))::integer
            ELSE NULL::date
        END AS data_estimada_abate,
    a.nome,
    a.castrado,
    a.data_nascimento_estimada,
    a.categoria_manual,
    COALESCE(p.partos, 0::bigint)::integer AS partos,
    car.liberacao AS carencia_abate_ate,
    car.liberacao IS NOT NULL AS em_carencia_abate,
    COALESCE(a.data_entrada, lc.data_chegada, lc.data_compra,
        CASE
            WHEN a.origem::text ~~* 'nasc%'::text THEN a.data_nascimento
            ELSE NULL::date
        END, (a.created_at AT TIME ZONE 'America/Sao_Paulo'::text)::date) AS data_entrada,
    a.data_castracao,
    a.castracao_metodo,
    g.data_ini AS gmd_data_ini,
    g.data_fim AS gmd_data_fim,
    g.dias AS gmd_dias,
    a.baixa_data,
    a.baixa_tipo,
    a.baixa_causa,
    a.id_oficial,
    a.id_oficial_tipo,
    a.mae_id,
    a.pai_id,
    a.pai_nome_externo,
    a.fornecedor_id,
    a.origem_documento,
    a.origem_parceiro_nome,
    a.foto_url
   FROM animais a
     LEFT JOIN fazendas f ON a.fazenda_id = f.id
     LEFT JOIN lotes_compra lc ON lc.id = a.lote_compra_id
     LEFT JOIN LATERAL ( SELECT x.ganho_kg,
            x.dias,
            x.data_ini,
            x.data_fim
           FROM fn_gmd_animais(a.tenant_id, ARRAY[a.id]) x(animal_id, ganho_kg, dias, data_ini, data_fim)) g ON true
     LEFT JOIN LATERAL ( SELECT count(*) AS partos
           FROM eventos_reprodutivos er
          WHERE er.animal_id = a.id AND er.tenant_id = a.tenant_id AND er.deleted_at IS NULL AND lower(er.tipo_evento) = 'parto'::text AND (COALESCE(lower(er.status), 'completed'::text) <> ALL (ARRAY['cancelled'::text, 'draft'::text]))) p ON true
     LEFT JOIN ( SELECT c.animal_id,
            max(c.liberacao) AS liberacao
           FROM fn_animais_em_carencia_abate(NULL::uuid, NULL::date) c(animal_id, liberacao, manejo)
          GROUP BY c.animal_id) car ON car.animal_id = a.id
  WHERE a.deleted_at IS NULL;
ALTER VIEW public.vw_animais_metricas_dashboard SET (security_invoker = true);
REVOKE ALL ON public.vw_animais_metricas_dashboard FROM anon;
