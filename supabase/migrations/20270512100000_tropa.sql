-- Etapa 4, parte 1 das criações: tropa (cavalos, muares e jumentos).
-- A espécie nasce guardada: nenhum cliente vê nem cadastra enquanto o administrador não mudar a situação dela.
-- Gado: nada muda. O calendário sanitário passa a ser de cada criação, e o que já existe continua dos bovinos.
do $guarda$
declare
  r record;
begin
  for r in select * from (values
    ('public.fn_categoria_do_animal(animais)', 'c66a272261a392aa4891a43b176c4db8'),
    ('public.fn_categoria_calculavel(text,text)', 'b698eab80ede69a3f03824b5b81eaaf7'),
    ('public.fn_sanidade_pendencias_core(uuid,integer,uuid[])', '0d26295ccf3a1e16de56dcb492e53b4e'),
    ('public.sanidade_cobertura_calendario(uuid,text)', '6f6fe9803996ef06a00235a852113749'),
    ('public.sanidade_cobertura_por_item(uuid,text)', '3f8b3e1333e7c6dcbab7258eeba96aa5'),
    ('public.custo_animais_resumo(uuid,uuid[],uuid,uuid)', '8c18d028fb4433af9dd1408225701c12'),
    ('public.custo_animal_itens(uuid,uuid)', 'bf99d75d589d5ed395f4650b42cac9f4'),
    ('public.margem_romaneio(uuid)', '5809c60c968c1bba66e0b3938a2c52f5'),
    ('public.salvar_protocolo_sanitario_template(uuid,uuid,text,text,text,jsonb)', '4c01e2ad0e0e15279ce23861290338a9'),
    ('public.fn_matrizes_inaptas_cobertura(uuid,uuid[],date,text[])', 'c6106e86ad2bb7b04aefd43a89bb73df'),
    ('public.reproducao_criar_cria(uuid,uuid,jsonb,text)', 'b6fd94acf0390b7744e1b035a555b6ac')
  ) x(funcao, esperado) loop
    if md5(pg_get_functiondef(r.funcao::regprocedure)) <> r.esperado then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.funcao;
    end if;
  end loop;
end
$guarda$;

-- idade e descanso mínimos para cobrir: os das configurações são do gado
alter table public.especies add column idade_min_cobertura_meses integer, add column dias_min_pos_parto integer;
update public.especies set idade_min_cobertura_meses = 14, dias_min_pos_parto = 30 where id = 'bovino';
insert into public.especies (id, nome, criacao_limite, vende_por_arroba, kg_por_arroba, rendimento_padrao_pct, rendimento_min_pct, rendimento_max_pct, gestacao_padrao_dias, gestacao_min_dias, gestacao_max_dias, cobertura_ate_parto_max_dias, intervalo_entre_partos_min_dias, parto_min_dias, toque_max_dias, peso_nascer_max_kg, desmama_min_dias, desmama_max_dias, gmd_min_kg, gmd_max_kg, peso_min_kg, peso_max_kg, cria_max_meses, jovem_max_meses, matriz_idade_meses, peso_terminado_kg, peso_terminado_femea_kg, peso_sem_pesagem_kg, idade_min_cobertura_meses, dias_min_pos_parto) values ('equino', 'Tropa', 'tropa', false, 15, 50, 40, 60, 340, 310, 390, 400, 300, 300, 390, 90, 120, 365, 0.05, 2, 20, 1200, 12, 36, 36, 500, 440, 400, 24, 5);
alter table public.especies alter column idade_min_cobertura_meses set not null, alter column dias_min_pos_parto set not null;

-- sem "terminado": cavalo não tem peso de abate
insert into public.especies_categorias (especie_id, papel, nome, reconhece, ua_sem_pesagem) values
  ('equino', 'cria_macho', 'Potro', '^potro', 0.5),
  ('equino', 'cria_femea', 'Potra', '^potra', 0.5),
  ('equino', 'jovem_inteiro', 'Potro', '^potro', 0.5),
  ('equino', 'jovem_castrado', 'Potro', '^potro', 0.5),
  ('equino', 'jovem_femea', 'Potra', '^potra', 0.5),
  ('equino', 'matriz', 'Égua', '^[eé]gua', 0.9),
  ('equino', 'reprodutor', 'Garanhão', '^garanh', 1),
  ('equino', 'magro', 'Cavalo', '^cavalo', 0.9);

insert into public.especies_racas (especie_id, raca, gestacao_dias) values
  ('equino', 'Quarto de Milha', 340),
  ('equino', 'Mangalarga Marchador', 340),
  ('equino', 'Mangalarga', 340),
  ('equino', 'Campolina', 340),
  ('equino', 'Crioulo', 340),
  ('equino', 'Pantaneiro', 340),
  ('equino', 'Nordestino', 340),
  ('equino', 'Puro-Sangue Inglês', 340),
  ('equino', 'Árabe', 340),
  ('equino', 'Appaloosa', 340),
  ('equino', 'Paint Horse', 340),
  ('equino', 'Lusitano', 340),
  ('equino', 'Jumento Pêga', 365),
  ('equino', 'Jumento Nordestino', 365),
  ('equino', 'Jumento Paulista', 365);

-- tipo do animal dentro da espécie: muda o nome da categoria e diz se ele pode reproduzir
create table public.especies_tipos (
  especie_id text not null references public.especies(id),
  id text not null,
  nome text not null,
  categoria_macho text,
  categoria_femea text,
  reproduz boolean not null default true,
  primary key (especie_id, id)
);
alter table public.especies_tipos enable row level security;
create policy especies_tipos_leitura on public.especies_tipos for select to authenticated using (true);
revoke all on public.especies_tipos from public, anon, authenticated;
grant select on public.especies_tipos to authenticated;
grant all on public.especies_tipos to service_role;
insert into public.especies_tipos (especie_id, id, nome, categoria_macho, categoria_femea, reproduz) values
  ('equino', 'cavalo', 'Cavalo ou égua', null, null, true),
  ('equino', 'muar', 'Burro ou mula', 'Burro', 'Mula', false),
  ('equino', 'jumento', 'Jumento ou jumenta', 'Jumento', 'Jumenta', true);

alter table public.animais
  add column tipo_id text,
  add column funcao text,
  add column registro_associacao text,
  add column responsavel text,
  add constraint animais_tipo_da_especie foreign key (especie_id, tipo_id) references public.especies_tipos (especie_id, id);

create function public.trg_animal_tipo()
 returns trigger
 language plpgsql
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_brinco text;
  v_mae text;
  v_pai text;
begin
  -- sem escolha: a cria é do tipo dos pais; égua com jumento (ou jumenta com cavalo) dá burro ou mula
  if new.tipo_id is null and new.especie_id = 'equino' then
    select g.tipo_id into v_mae from animais g where g.id = new.mae_id and g.tenant_id = new.tenant_id;
    select g.tipo_id into v_pai from animais g
     where g.tenant_id = new.tenant_id and g.especie_id = new.especie_id and g.sexo = 'M' and g.deleted_at is null
       and (g.id = new.pai_id or (new.pai_id is null and upper(btrim(g.brinco)) = upper(btrim(new.pai_brinco))))
     order by (g.fazenda_id = new.fazenda_id) desc limit 1;
    new.tipo_id := case when v_mae <> v_pai then 'muar' else coalesce(v_mae, v_pai, 'cavalo') end;
  end if;
  if new.mae_id is not null or new.pai_id is not null then
    select g.brinco into v_brinco from animais g join especies_tipos t on t.especie_id = g.especie_id and t.id = g.tipo_id
     where g.id in (new.mae_id, new.pai_id) and g.tenant_id = new.tenant_id and not t.reproduz limit 1;
    if v_brinco is not null then
      raise exception 'Burro e mula não reproduzem: % não pode ser mãe nem pai.', v_brinco using errcode = 'P0001';
    end if;
  end if;
  return new;
end
$function$;
create trigger trg_animal_tipo before insert or update of tipo_id, especie_id, mae_id, pai_id on public.animais
  for each row execute function public.trg_animal_tipo();

create function public.trg_reproducao_so_fertil()
 returns trigger
 language plpgsql
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_brinco text;
begin
  select g.brinco into v_brinco from animais g join especies_tipos t on t.especie_id = g.especie_id and t.id = g.tipo_id
   where g.id in (new.animal_id, new.touro_animal_id) and g.tenant_id = new.tenant_id and not t.reproduz limit 1;
  if v_brinco is not null then
    raise exception 'Burro e mula não reproduzem: % não entra em reprodução.', v_brinco using errcode = 'P0001';
  end if;
  return new;
end
$function$;
create trigger trg_reproducao_so_fertil before insert or update of animal_id, touro_animal_id on public.eventos_reprodutivos
  for each row execute function public.trg_reproducao_so_fertil();
revoke all on function public.trg_animal_tipo(), public.trg_reproducao_so_fertil() from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.fn_categoria_do_animal(a animais)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT coalesce((SELECT CASE upper(a.sexo) WHEN 'M' THEN t.categoria_macho WHEN 'F' THEN t.categoria_femea END
                     FROM public.especies_tipos t WHERE t.especie_id = a.especie_id AND t.id = a.tipo_id), public.fn_categoria_animal(
    a.especie_id, a.sexo, a.data_nascimento, a.castrado, a.numero_partos, a.finalidade,
    coalesce(nullif(a.peso_atual, 0), a.peso_inicial),
    CASE WHEN a.especie_id = 'bovino' THEN public.fn_pecuaria_parametro(a.tenant_id, 'pesoBoiGordo', 200, 1500, e.peso_terminado_kg, a.fazenda_id)
         WHEN EXISTS (SELECT 1 FROM public.especies_categorias k WHERE k.especie_id = a.especie_id AND k.papel = 'terminado') THEN e.peso_terminado_kg END,
    CASE WHEN a.especie_id = 'bovino' THEN public.fn_pecuaria_parametro(a.tenant_id, 'idadeVaca', 6, 120, e.matriz_idade_meses, a.fazenda_id)
         ELSE e.matriz_idade_meses END,
    (now() AT TIME ZONE 'America/Sao_Paulo')::date))
  FROM public.especies e WHERE e.id = a.especie_id
$function$;

CREATE OR REPLACE FUNCTION public.fn_categoria_calculavel(p_especie text, p_categoria text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT coalesce(btrim(p_categoria), '') = ''
      OR EXISTS (SELECT 1 FROM public.especies_categorias c WHERE c.especie_id = p_especie AND c.nome = btrim(p_categoria))
      OR EXISTS (SELECT 1 FROM public.especies_tipos t WHERE t.especie_id = p_especie AND btrim(p_categoria) IN (t.categoria_macho, t.categoria_femea))
$function$;

drop trigger trg_z_animal_categoria on public.animais;
create trigger trg_z_animal_categoria before insert or update of sexo, data_nascimento, castrado, numero_partos, finalidade, peso_atual, categoria, categoria_manual, tipo_id
  on public.animais for each row execute function public.trg_animal_categoria();

-- calendário sanitário de cada criação: vacina de boi não é cobrada do cavalo
alter table public.calendario_sanitario add column especie_id text not null default 'bovino' references public.especies(id);
drop index public.ux_calendario_sanitario_nome;
create unique index ux_calendario_sanitario_nome on public.calendario_sanitario using btree (tenant_id, especie_id, lower(btrim(nome)));

CREATE OR REPLACE FUNCTION public.fn_sanidade_pendencias_core(p_tenant uuid, p_dias_aviso integer, p_animal_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS TABLE(item_id uuid, item_nome text, obrigatoria boolean, animal_id uuid, brinco text, lote_id uuid, lote_nome text, ultima_aplicacao date, vencimento date, situacao text, idade_meses integer, agendado_para date, bloqueia_embarque boolean, fazenda_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := p_tenant;
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    p_dias_aviso := GREATEST(0, LEAST(COALESCE(p_dias_aviso, 30), 365));

    RETURN QUERY
    WITH base AS (
        SELECT c.id AS cid, c.nome, c.obrigatoria AS obrig, c.intervalo_dias, c.idade_min_meses, c.idade_max_meses,
               c.mes_campanha, c.bloqueia_embarque AS bloq,
               a.id AS aid, a.fazenda_id AS fid, a.brinco AS br, a.lote_id AS lid, l.nome AS lnome, a.data_nascimento,
               CASE WHEN a.data_nascimento IS NULL THEN NULL
                    ELSE (extract(year FROM age(v_hoje, a.data_nascimento)) * 12
                          + extract(month FROM age(v_hoje, a.data_nascimento)))::int END AS idade_m,
               (SELECT max(s.data_manejo)::date FROM sanidade s
                 WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL AND upper(s.status) = 'REALIZADO'
                   AND (s.animal_id = a.id
                        OR EXISTS (SELECT 1 FROM sanidade_animais sa WHERE sa.sanidade_id = s.id AND sa.animal_id = a.id)
                        OR (s.animal_id IS NULL AND s.lote_id IS NOT NULL AND s.lote_id = a.lote_id
                            AND NOT EXISTS (SELECT 1 FROM sanidade_animais sb WHERE sb.sanidade_id = s.id)))
                   AND (s.calendario_item_id = c.id
                        OR (c.produto_id IS NOT NULL AND s.produto_id = c.produto_id)
                        -- BOV-B-19: o vínculo (item do calendário ou produto) manda; o texto do título só vale
                        -- para manejo sem vínculo comparável.
                        OR (s.calendario_item_id IS NULL AND (c.produto_id IS NULL OR s.produto_id IS NULL)
                            AND (public.fn_sanidade_norm(s.titulo) LIKE '%' || public.fn_sanidade_norm(c.titulo_busca) || '%'
                                 OR public.fn_sanidade_norm(s.produto) LIKE '%' || public.fn_sanidade_norm(c.titulo_busca) || '%')))
               ) AS ultima,
               (SELECT min(s.data_manejo)::date FROM sanidade s
                 WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL AND upper(s.status) = 'PENDENTE'
                   AND s.calendario_item_id = c.id
                   AND (s.animal_id = a.id OR (s.animal_id IS NULL AND s.lote_id IS NOT NULL AND s.lote_id = a.lote_id)
                        OR (s.animal_id IS NULL AND s.lote_id IS NULL AND a.id = ANY (s.alvo_animais)))
               ) AS agendado
          FROM calendario_sanitario c
          JOIN animais a ON a.tenant_id = c.tenant_id AND a.especie_id = c.especie_id AND a.deleted_at IS NULL
                        AND (CASE WHEN p_animal_ids IS NOT NULL THEN a.id = ANY (p_animal_ids)
                                  ELSE upper(COALESCE(a.status, '')) IN ('ATIVO', 'QUARENTENA') END)
          LEFT JOIN lotes l ON l.id = a.lote_id
         WHERE c.tenant_id = v_tenant AND c.ativo
           AND (c.categoria IS NULL OR public.fn_sanidade_norm(a.categoria::text) = public.fn_sanidade_norm(c.categoria))
           AND (c.sexo IS NULL OR upper(left(COALESCE(a.sexo::text, ''), 1)) = c.sexo)
    ), calc AS (
        SELECT b.*,
               (b.idade_min_meses = 0 AND b.idade_max_meses IS NULL) AS sem_faixa,
               CASE
                 WHEN b.ultima IS NULL THEN NULL
                 WHEN b.intervalo_dias IS NOT NULL THEN b.ultima + b.intervalo_dias
                 WHEN b.mes_campanha IS NOT NULL THEN (
                     SELECT (m.d)::date
                       FROM generate_series(date_trunc('month', b.ultima)::date + interval '1 month',
                                            date_trunc('month', b.ultima)::date + interval '25 months',
                                            interval '1 month') AS m(d)
                      WHERE extract(month FROM m.d)::int = ANY (b.mes_campanha)
                        AND (b.idade_max_meses IS NULL
                             OR (b.data_nascimento IS NOT NULL
                                 AND (extract(year FROM age(m.d::date, b.data_nascimento)) * 12
                                      + extract(month FROM age(m.d::date, b.data_nascimento))) <= b.idade_max_meses))
                      ORDER BY m.d LIMIT 1)
               END AS venc
          FROM base b
    ), sit AS (
        SELECT k.*,
               CASE
                 WHEN k.ultima IS NULL THEN
                      CASE WHEN k.idade_max_meses IS NOT NULL AND k.idade_m IS NOT NULL AND k.idade_m > k.idade_max_meses
                                THEN 'FORA_DO_PRAZO'
                           WHEN k.sem_faixa OR (k.idade_m IS NOT NULL AND k.idade_m >= k.idade_min_meses) THEN 'NUNCA'
                           ELSE NULL END
                 WHEN k.venc IS NULL THEN NULL                 -- dose única já feita (ou sem campanha futura na faixa)
                 WHEN k.venc < v_hoje THEN 'VENCIDA'
                 WHEN k.venc <= v_hoje + p_dias_aviso THEN 'A_VENCER'
                 ELSE NULL END AS sit
          FROM calc k
    )
    SELECT s.cid, s.nome, s.obrig, s.aid, s.br, s.lid, s.lnome, s.ultima,
           CASE WHEN s.ultima IS NULL AND s.data_nascimento IS NOT NULL
                THEN (s.data_nascimento + make_interval(months => s.idade_min_meses))::date
                ELSE s.venc END,
           s.sit, s.idade_m, s.agendado, s.bloq, s.fid
      FROM sit s
     WHERE s.sit IS NOT NULL
     ORDER BY (s.sit = 'FORA_DO_PRAZO') DESC, s.obrig DESC, s.sit, 9 NULLS LAST, s.br;
END $function$;

CREATE OR REPLACE FUNCTION public.sanidade_cobertura_calendario(p_fazenda_id uuid DEFAULT NULL::uuid, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_fazenda uuid := auth_helpers.fazenda_efetiva(p_fazenda_id);
    v_aplicaveis int; v_pendentes int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a sanidade.' USING ERRCODE = '42501';
    END IF;

    WITH pend AS MATERIALIZED (
        SELECT k.item_id, k.animal_id FROM public.fn_sanidade_pendencias_core(v_tenant, 0, NULL) k
         WHERE k.situacao IN ('NUNCA', 'VENCIDA', 'FORA_DO_PRAZO')
    ), aplicaveis AS (
        SELECT c.id AS item_id, a.id AS animal_id
          FROM calendario_sanitario c
          JOIN animais a ON a.tenant_id = c.tenant_id AND a.especie_id = c.especie_id AND a.deleted_at IS NULL
                        AND upper(COALESCE(a.status, '')) IN ('ATIVO', 'QUARENTENA')
         WHERE c.tenant_id = v_tenant AND c.ativo
           AND (v_fazenda IS NULL OR a.fazenda_id = v_fazenda)
           AND (p_especie IS NULL OR a.especie_id = p_especie)
           AND auth_helpers.pode_fazenda(a.fazenda_id)
           AND (c.categoria IS NULL OR public.fn_sanidade_norm(a.categoria::text) = public.fn_sanidade_norm(c.categoria))
           AND (c.sexo IS NULL OR upper(left(COALESCE(a.sexo::text, ''), 1)) = c.sexo)
           AND ((c.idade_min_meses = 0 AND c.idade_max_meses IS NULL)
                OR (a.data_nascimento IS NOT NULL
                    AND extract(year FROM age(v_hoje, a.data_nascimento)) * 12
                        + extract(month FROM age(v_hoje, a.data_nascimento)) >= c.idade_min_meses))
    )
    SELECT count(*),
           count(*) FILTER (WHERE EXISTS (SELECT 1 FROM pend k WHERE k.item_id = x.item_id AND k.animal_id = x.animal_id))
      INTO v_aplicaveis, v_pendentes
      FROM aplicaveis x;

    RETURN jsonb_build_object('aplicaveis', v_aplicaveis, 'pendentes', v_pendentes);
END $function$;

CREATE OR REPLACE FUNCTION public.sanidade_cobertura_por_item(p_fazenda_id uuid DEFAULT NULL::uuid, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje date := public.fn_hoje_tenant();
    v_res jsonb;
BEGIN /*pct05-fazenda*/
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a sanidade.' USING ERRCODE = '42501';
    END IF;
    IF p_fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(p_fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
    END IF;

    WITH pend AS (
        SELECT k.item_id, count(*) AS pendentes
          FROM public.fn_sanidade_pendencias_core(v_tenant, 0, NULL) k
         WHERE k.situacao IN ('NUNCA', 'VENCIDA')
           AND (p_fazenda_id IS NULL OR k.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(k.fazenda_id)
           AND (p_especie IS NULL OR EXISTS (SELECT 1 FROM public.animais e WHERE e.id = k.animal_id AND e.especie_id = p_especie))
         GROUP BY k.item_id
    ), eleg AS (
        SELECT c.id AS item_id, c.nome, c.obrigatoria, count(a.id) AS elegiveis
          FROM calendario_sanitario c
          LEFT JOIN animais a ON a.tenant_id = c.tenant_id AND a.especie_id = c.especie_id AND a.deleted_at IS NULL
               AND upper(COALESCE(a.status, '')) IN ('ATIVO', 'QUARENTENA')
               AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(a.fazenda_id)
               AND (p_especie IS NULL OR a.especie_id = p_especie)
               AND (c.categoria IS NULL OR public.fn_sanidade_norm(a.categoria::text) = public.fn_sanidade_norm(c.categoria))
               AND (c.sexo IS NULL OR upper(left(COALESCE(a.sexo::text, ''), 1)) = c.sexo)
               AND ((c.idade_min_meses = 0 AND c.idade_max_meses IS NULL)
                    OR (a.data_nascimento IS NOT NULL
                        AND (extract(year FROM age(v_hoje, a.data_nascimento)) * 12 + extract(month FROM age(v_hoje, a.data_nascimento))) >= c.idade_min_meses
                        AND (c.idade_max_meses IS NULL
                             OR (extract(year FROM age(v_hoje, a.data_nascimento)) * 12 + extract(month FROM age(v_hoje, a.data_nascimento))) <= c.idade_max_meses)))
         WHERE c.tenant_id = v_tenant AND c.ativo AND (p_especie IS NULL OR c.especie_id = p_especie)
         GROUP BY c.id, c.nome, c.obrigatoria
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'item_id', e.item_id, 'item', e.nome, 'obrigatoria', e.obrigatoria,
               'elegiveis', e.elegiveis, 'pendentes', LEAST(COALESCE(p.pendentes, 0), e.elegiveis),
               'em_dia', GREATEST(e.elegiveis - COALESCE(p.pendentes, 0), 0),
               'cobertura_pct', CASE WHEN e.elegiveis > 0
                    THEN round(100.0 * GREATEST(e.elegiveis - COALESCE(p.pendentes, 0), 0) / e.elegiveis, 1) END)
               ORDER BY e.obrigatoria DESC, e.nome), '[]'::jsonb)
      INTO v_res
      FROM eleg e LEFT JOIN pend p ON p.item_id = e.item_id;
    RETURN v_res;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_matrizes_inaptas_cobertura(p_tenant uuid, p_animais uuid[], p_data date, p_regras text[] DEFAULT ARRAY['PRENHA'::text, 'POS_PARTO'::text, 'IDADE'::text, 'PESO'::text])
 RETURNS TABLE(animal_id uuid, brinco text, motivo text, detalhe text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
#variable_conflict use_column
BEGIN
    RETURN QUERY
    WITH par AS (
        -- REP-13: o parametro e o da fazenda de cada matriz (uma leitura por fazenda).
        SELECT f.fid,
               public.fn_pecuaria_parametro(p_tenant, 'diasMinimosPosParto', 0, 120, 30, f.fid)::int AS pos_parto,
               public.fn_pecuaria_parametro(p_tenant, 'idadeMinimaCoberturaMeses', 0, 48, 14, f.fid)::int AS idade_min,
               public.fn_pecuaria_parametro(p_tenant, 'pesoMinimoCoberturaKg', 0, 700, 0, f.fid) AS peso_min
          FROM (SELECT DISTINCT a.fazenda_id AS fid FROM animais a
                 WHERE a.tenant_id = p_tenant AND a.id = ANY (p_animais)) f
    ),
    sel AS (
        SELECT a.id,
               COALESCE(a.brinco, a.id::text) AS brinco,
               a.data_nascimento,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0)) AS peso,
               -- os mínimos das configurações são do gado; as outras espécies usam os delas
               CASE WHEN a.especie_id = 'bovino' THEN pr.pos_parto ELSE sp.dias_min_pos_parto END AS pos_parto,
               CASE WHEN a.especie_id = 'bovino' THEN pr.idade_min ELSE sp.idade_min_cobertura_meses END AS idade_min,
               CASE WHEN a.especie_id = 'bovino' THEN pr.peso_min ELSE 0 END AS peso_min,
               sp.cobertura_ate_parto_max_dias AS cobertura_max
          FROM animais a
          JOIN especies sp ON sp.id = a.especie_id
          JOIN par pr ON pr.fid IS NOT DISTINCT FROM a.fazenda_id
         WHERE a.tenant_id = p_tenant AND a.id = ANY (p_animais)
    ),
    conclusivo AS (
        -- Último evento que decide a situação da matriz até a data.
        SELECT DISTINCT ON (e.animal_id)
               e.animal_id AS aid, e.tipo_evento, e.resultado, e.data_evento
          FROM eventos_reprodutivos e
         WHERE e.tenant_id = p_tenant
           AND e.animal_id = ANY (p_animais)
           AND e.deleted_at IS NULL
           AND COALESCE(e.status, 'completed') = 'completed'
           AND e.data_evento <= p_data
           AND ((e.tipo_evento = 'Palpação' AND e.resultado IN ('Prenha', 'Vazia'))
                OR e.tipo_evento = 'Parto')
         ORDER BY e.animal_id, e.data_evento DESC, e.created_at DESC
    ),
    parto AS (
        SELECT e.animal_id AS aid, max(e.data_evento) AS data_parto
          FROM eventos_reprodutivos e
         WHERE e.tenant_id = p_tenant
           AND e.animal_id = ANY (p_animais)
           AND e.deleted_at IS NULL
           AND COALESCE(e.status, 'completed') = 'completed'
           AND e.tipo_evento = 'Parto'
           AND e.data_evento <= p_data
         GROUP BY e.animal_id
    )
    SELECT s.id, s.brinco, 'PRENHA'::text,
           'toque positivo em ' || to_char(c.data_evento, 'DD/MM/YYYY')
      FROM sel s JOIN conclusivo c ON c.aid = s.id
     WHERE 'PRENHA' = ANY (p_regras)
       AND c.tipo_evento = 'Palpação' AND c.resultado = 'Prenha'
       AND c.data_evento >= p_data - s.cobertura_max
    UNION ALL
    SELECT s.id, s.brinco, 'POS_PARTO'::text,
           (p_data - p.data_parto)::text || ' dia(s) do parto'
      FROM sel s JOIN parto p ON p.aid = s.id
     WHERE 'POS_PARTO' = ANY (p_regras)
       AND s.pos_parto > 0
       AND (p_data - p.data_parto) < s.pos_parto
    UNION ALL
    SELECT s.id, s.brinco, 'IDADE'::text,
           'nascida em ' || to_char(s.data_nascimento, 'DD/MM/YYYY')
      FROM sel s
     WHERE 'IDADE' = ANY (p_regras)
       AND s.idade_min > 0
       AND s.data_nascimento IS NOT NULL
       AND p_data < (s.data_nascimento + make_interval(months => s.idade_min))::date
    UNION ALL
    SELECT s.id, s.brinco, 'PESO'::text,
           round(s.peso)::text || ' kg'
      FROM sel s
     WHERE 'PESO' = ANY (p_regras)
       AND s.peso_min > 0
       AND s.peso IS NOT NULL
       AND s.peso < s.peso_min;
END;
$function$;

CREATE OR REPLACE FUNCTION public.reproducao_criar_cria(p_evento_id uuid, p_tenant_id uuid, p_cria jsonb, p_touro text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ev       RECORD;
    v_mae      RECORD;
    v_pai      RECORD;
    v_lot      RECORD;
    v_brinco   text := NULLIF(btrim(COALESCE(p_cria->>'brinco', '')), '');
    v_sexo     text := CASE WHEN p_cria->>'sexo' ILIKE 'F%' THEN 'F' ELSE 'M' END;
    v_peso     numeric := NULLIF(p_cria->>'peso_nascimento', '')::numeric;
    v_prov     boolean := false;
    v_base     text;
    v_i        int := 1;
    v_lote     uuid;
    v_ocupacao int;
    v_aviso    text;
    v_raca     text;
    v_comp     text;
    v_confirma boolean := false;
    v_id       uuid;
    v_cob      RECORD;
    v_doadora  RECORD;
    v_conc     text;
    v_raca_base text;
    v_mae_id   uuid;
BEGIN
    SELECT id, animal_id, data_evento, resultado INTO v_ev
      FROM eventos_reprodutivos WHERE id = p_evento_id AND tenant_id = p_tenant_id;
    SELECT id, brinco, raca, fazenda_id, lote_id, pasto_id, especie_id, aptidao_id, finalidade INTO v_mae
      FROM animais WHERE id = v_ev.animal_id AND tenant_id = p_tenant_id;
    IF v_mae.id IS NULL THEN
        RAISE EXCEPTION 'Matriz não encontrada para cadastrar a cria.';
    END IF;

    IF v_brinco IS NULL THEN
        -- Provisório: BZ-<mãe>-<ano>; a segunda cria do ano (gemelar) ganha -2.
        v_prov := true;
        v_base := CASE WHEN v_mae.especie_id = 'bovino' THEN 'BZ-' ELSE 'CRIA-' END || v_mae.brinco || '-' || to_char(v_ev.data_evento, 'YY');
        v_brinco := v_base;
        WHILE public.fn_brinco_ocupado(p_tenant_id, v_mae.fazenda_id, v_brinco) LOOP
            v_i := v_i + 1;
            v_brinco := v_base || '-' || v_i;
        END LOOP;
    ELSIF public.fn_brinco_ocupado(p_tenant_id, v_mae.fazenda_id, v_brinco) THEN
        RAISE EXCEPTION 'O brinco % já está em uso por outro animal. Informe outro brinco para a cria.', v_brinco;
    END IF;

    SELECT * INTO v_pai FROM public.fn_pai_da_gestacao(p_tenant_id, v_mae.id, v_ev.data_evento, p_touro);
    v_raca := v_mae.raca;
    v_conc := v_pai.tipo_concepcao;
    v_raca_base := v_mae.raca;
    v_mae_id := v_mae.id; -- PCT-31: mae_id; em TE/FIV passa a ser a doadora cadastrada (sem ela, fica a receptora)
    -- REP-11: em TE/FIV quem pariu é a RECEPTORA; a mãe genética da cria é a doadora (e a raça-base é a dela).
    SELECT e.metodo_cobertura, e.doadora_brinco INTO v_cob
      FROM eventos_reprodutivos e
     WHERE e.animal_id = v_mae.id AND e.tenant_id = p_tenant_id AND e.deleted_at IS NULL
       AND (e.status = 'completed' OR e.status IS NULL) AND e.tipo_evento IN ('IATF', 'Monta')
       AND e.data_evento <= v_ev.data_evento AND e.data_evento >= v_ev.data_evento - (public.fn_regras_do_animal(v_mae.id)).cobertura_ate_parto_max_dias
     ORDER BY e.data_evento DESC, e.created_at DESC LIMIT 1;
    IF FOUND AND v_cob.metodo_cobertura IN ('TE', 'FIV') AND NULLIF(btrim(COALESCE(v_cob.doadora_brinco, '')), '') IS NOT NULL THEN
        v_conc := v_cob.metodo_cobertura;
        SELECT a.id, a.raca INTO v_doadora FROM animais a
         WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND upper(btrim(a.brinco)) = upper(btrim(v_cob.doadora_brinco)) LIMIT 1;
        IF v_doadora.id IS NOT NULL THEN
            v_mae_id := v_doadora.id;
        END IF;
        IF NULLIF(btrim(COALESCE(v_doadora.raca, '')), '') IS NOT NULL THEN
            v_raca := v_doadora.raca;
            v_raca_base := v_doadora.raca;
        END IF;
    ELSIF FOUND AND v_cob.metodo_cobertura = 'IA' THEN
        v_conc := 'IA';
    END IF;
    IF NULLIF(btrim(COALESCE(v_pai.raca, '')), '') IS NOT NULL THEN
        IF NULLIF(btrim(COALESCE(v_raca, '')), '') IS NULL THEN
            v_raca := v_pai.raca; v_confirma := true;
        ELSIF lower(btrim(v_pai.raca)) <> lower(btrim(v_raca)) THEN
            v_raca := CASE WHEN v_mae.especie_id = 'bovino' THEN 'Cruzado (corte)' ELSE 'Sem raça definida' END;
            v_comp := '½ ' || btrim(v_pai.raca) || ' × ½ ' || btrim(v_raca_base);
        END IF;
    ELSIF v_pai.touro IS NOT NULL THEN
        -- Pai só com nome (sêmen) ou touro sem raça no cadastro: fica a da mãe até confirmarem.
        v_confirma := true;
    END IF;

    -- Lote da mãe: herda só se existir, aceitar o sexo da cria e tiver vaga (aviso, não bloqueio).
    v_lote := v_mae.lote_id;
    IF v_lote IS NOT NULL THEN
        SELECT capacidade, sexo_permitido, deleted_at, nome INTO v_lot
          FROM lotes WHERE id = v_lote AND tenant_id = p_tenant_id;
        IF NOT FOUND OR v_lot.deleted_at IS NOT NULL THEN
            v_lote := NULL; v_aviso := 'lote da mãe não existe mais';
        ELSIF COALESCE(upper(v_lot.sexo_permitido), 'MISTO') NOT IN ('MISTO', '')
              AND left(upper(v_lot.sexo_permitido), 1) <> v_sexo THEN
            v_lote := NULL; v_aviso := 'o lote "' || COALESCE(v_lot.nome, '?') || '" não aceita este sexo';
        ELSIF COALESCE(v_lot.capacidade, 0) > 0 THEN
            SELECT count(*) INTO v_ocupacao FROM animais
             WHERE lote_id = v_lote AND tenant_id = p_tenant_id AND deleted_at IS NULL
               AND upper(status) IN ('ATIVO', 'QUARENTENA');
            IF v_ocupacao >= v_lot.capacidade THEN
                v_lote := NULL;
                v_aviso := 'o lote "' || COALESCE(v_lot.nome, '?') || '" está lotado (' || v_ocupacao || '/' || v_lot.capacidade || ')';
            END IF;
        END IF;
    END IF;

    INSERT INTO animais (
        tenant_id, fazenda_id, brinco, sexo, raca, categoria, status, data_nascimento,
        peso_inicial, peso_atual, lote_id, pasto_id, especie_id, aptidao_id, finalidade,
        origem, mae_brinco, pai_brinco, tipo_parto, tipo_concepcao, receptora_brinco,
        parto_evento_id, brinco_provisorio, composicao_racial, raca_a_confirmar, mae_id
    ) VALUES (
        p_tenant_id, v_mae.fazenda_id, v_brinco, v_sexo, v_raca,
        public.fn_nome_da_categoria(v_mae.especie_id, CASE WHEN v_sexo = 'F' THEN 'cria_femea' ELSE 'cria_macho' END), 'ATIVO', v_ev.data_evento,
        v_peso, v_peso, v_lote, v_mae.pasto_id, v_mae.especie_id, v_mae.aptidao_id, v_mae.finalidade,
        'Nascimento na fazenda', CASE WHEN v_conc IN ('TE', 'FIV') AND v_cob.doadora_brinco IS NOT NULL THEN btrim(v_cob.doadora_brinco) ELSE v_mae.brinco END,
        v_pai.touro, v_ev.resultado, v_conc,
        CASE WHEN v_conc IN ('TE', 'FIV') AND v_cob.doadora_brinco IS NOT NULL THEN v_mae.brinco END,
        p_evento_id, v_prov, v_comp, v_confirma, v_mae_id
    ) RETURNING id INTO v_id;

    -- Peso ao nascer é a primeira pesagem: sem ela o GMD da cria começa sem ponto inicial.
    IF v_peso >= 5 THEN
        INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
        VALUES (p_tenant_id, v_mae.fazenda_id, v_id, v_peso, v_ev.data_evento, 'Peso ao nascer');
    END IF;

    IF v_aviso IS NOT NULL THEN
        UPDATE eventos_reprodutivos
           SET observacoes = btrim(COALESCE(observacoes, '') || ' [Aviso: cria ' || v_brinco || ' cadastrada sem lote — ' || v_aviso || '.]')
         WHERE id = p_evento_id;
    END IF;
    RETURN v_brinco;
END;
$function$;

CREATE OR REPLACE FUNCTION public.salvar_protocolo_sanitario_template(p_template_id uuid, p_fazenda_id uuid, p_nome text, p_categoria text, p_descricao text, p_etapas jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := auth_helpers.get_tenant_efetivo();
    v_id      uuid;
    v_sistema boolean;
    v_dono    uuid;
    v_etapa   jsonb;
    v_idx     int := 0;
    v_prod    uuid;
    v_tipo    text;
    v_semb    boolean;
    v_car     int;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para salvar protocolos sanitários.';
    END IF;
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão sem tenant.';
    END IF;
    IF p_nome IS NULL OR btrim(p_nome) = '' THEN
        RAISE EXCEPTION 'Informe o nome do protocolo.';
    END IF;
    p_etapas := COALESCE(p_etapas, '[]'::jsonb);
    IF jsonb_typeof(p_etapas) <> 'array' THEN
        RAISE EXCEPTION 'Etapas inválidas.';
    END IF;
    IF p_fazenda_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda inválida para este tenant.';
    END IF;

    IF p_template_id IS NULL THEN
        INSERT INTO protocolo_sanitario_templates (tenant_id, fazenda_id, nome, descricao, categoria, is_sistema)
        VALUES (v_tenant, p_fazenda_id, btrim(p_nome), NULLIF(btrim(COALESCE(p_descricao, '')), ''),
                COALESCE(NULLIF(btrim(COALESCE(p_categoria, '')), ''), 'VACINAÇÃO'), false)
        RETURNING id INTO v_id;
    ELSE
        SELECT is_sistema, tenant_id INTO v_sistema, v_dono
          FROM protocolo_sanitario_templates WHERE id = p_template_id FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Protocolo não encontrado.';
        END IF;
        IF v_sistema THEN
            RAISE EXCEPTION 'Protocolos do sistema são somente leitura. Copie para personalizar.';
        END IF;
        IF v_dono IS DISTINCT FROM v_tenant THEN
            RAISE EXCEPTION 'Protocolo não pertence ao seu tenant.';
        END IF;
        v_id := p_template_id;
        UPDATE protocolo_sanitario_templates
           SET nome = btrim(p_nome),
               descricao = NULLIF(btrim(COALESCE(p_descricao, '')), ''),
               categoria = COALESCE(NULLIF(btrim(COALESCE(p_categoria, '')), ''), categoria)
         WHERE id = v_id;
        DELETE FROM protocolo_sanitario_etapas WHERE template_id = v_id;
    END IF;

    FOR v_etapa IN SELECT * FROM jsonb_array_elements(p_etapas)
    LOOP
        v_idx := v_idx + 1;
        v_prod := NULLIF(v_etapa->>'produto_id', '')::uuid;
        IF v_prod IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM produtos WHERE id = v_prod AND tenant_id = v_tenant
        ) THEN
            RAISE EXCEPTION 'A etapa % referencia um produto que não é do seu tenant.', v_idx;
        END IF;
        IF btrim(COALESCE(v_etapa->>'produto_nome', '')) = '' AND v_prod IS NULL THEN
            RAISE EXCEPTION 'A etapa % está sem produto.', v_idx;
        END IF;
        -- PCT-21 (SAN-04): etapa sem produto do estoque só vale com "sem baixa de estoque" + carência de abate.
        v_semb := lower(COALESCE(v_etapa->>'sem_baixa', 'false')) IN ('true', 't', '1');
        v_car  := NULLIF(btrim(COALESCE(v_etapa->>'carencia_abate_dias', '')), '')::int;
        IF v_prod IS NULL AND (NOT v_semb OR v_car IS NULL OR v_car < 0) THEN
            RAISE EXCEPTION 'A etapa % não tem produto do estoque: escolha o produto ou marque "sem baixa de estoque" e informe a carência de abate em dias.', v_idx;
        END IF;
        IF v_prod IS NOT NULL THEN
            v_semb := false;   -- com produto, a baixa e a carência vêm do cadastro do produto
        END IF;
        -- SAN-05: natureza da etapa (padrão pela categoria do protocolo).
        v_tipo := lower(NULLIF(btrim(COALESCE(v_etapa->>'tipo', '')), ''));
        IF v_tipo IS NULL THEN
            SELECT CASE WHEN upper(COALESCE(categoria, '')) LIKE 'VACIN%' THEN 'vacina'
                        WHEN upper(COALESCE(categoria, '')) LIKE 'VERMIF%' THEN 'vermifugo'
                        ELSE 'medicamento' END
              INTO v_tipo FROM protocolo_sanitario_templates WHERE id = v_id;
        END IF;
        IF v_tipo NOT IN ('vacina', 'vermifugo', 'medicamento', 'exame', 'cirurgia', 'casco', 'dentes', 'outro') THEN
            RAISE EXCEPTION 'A etapa % tem um tipo de manejo inválido: %.', v_idx, v_tipo;
        END IF;
        INSERT INTO protocolo_sanitario_etapas (
            template_id, dia_relativo, produto_id, produto_nome, dose, via, ordem,
            carencia_abate_dias, tipo, sem_baixa
        ) VALUES (
            v_id,
            COALESCE((v_etapa->>'dia_relativo')::int, 0),
            v_prod,
            NULLIF(btrim(COALESCE(v_etapa->>'produto_nome', '')), ''),
            NULLIF(btrim(COALESCE(v_etapa->>'dose', '')), ''),
            NULLIF(btrim(COALESCE(v_etapa->>'via', '')), ''),
            v_idx - 1,
            CASE WHEN v_prod IS NULL THEN v_car END, v_tipo, v_semb
        );
    END LOOP;

    RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.custo_animais_resumo(p_tenant_id uuid, p_animal_ids uuid[] DEFAULT NULL::uuid[], p_lote_id uuid DEFAULT NULL::uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(animal_id uuid, aquisicao numeric, nutricao numeric, sanidade numeric, reproducao numeric, estoque numeric, maquinario numeric, frete numeric, despesas numeric, total numeric, status text, lote_id uuid, e_perda boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_custom_plan'
AS $function$
#variable_conflict use_column
DECLARE
    v_desmama int;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    -- Custo é dado financeiro: sem a permissão, nada é calculado.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;
    v_desmama := public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int;

    RETURN QUERY
    WITH alvo AS (
        SELECT a.id, a.status AS st, COALESCE(a.lote_id, a.lote_saida_id) AS lote,
               -- bezerro nascido na fazenda: custo zero até a desmama real (data_desmama) ou, sem ela, nascimento + diasDesmama (D-06)
               CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                     AND (a.data_desmama IS NOT NULL OR a.data_nascimento IS NOT NULL)
                    THEN COALESCE(a.data_desmama, a.data_nascimento + v_desmama) END AS fim_cria,
               -- custo de formação (parâmetro da fazenda): entra no bezerro nascido já desmamado ou vendido.
               -- É gerencial: não altera valor_compra, DRE de resultado nem LCDPR.
               CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                     AND (COALESCE(a.data_desmama, a.data_nascimento + v_desmama) <= public.fn_hoje()
                          OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'))
                     AND a.especie_id = 'bovino' AND COALESCE(a.valor_compra, 0) <= 0  -- V-11: valor de implantação digitado substitui a formação
                    THEN public.fn_pecuaria_parametro(p_tenant_id, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id)
                    ELSE 0 END AS formacao
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
           AND (p_animal_ids IS NULL OR a.id = ANY (p_animal_ids))
           AND (p_lote_id IS NULL OR COALESCE(a.lote_id, a.lote_saida_id) = p_lote_id)
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ), soma AS (
        SELECT l.animal_id AS aid,
               sum(l.valor) FILTER (WHERE l.componente = 'AQUISICAO') AS aq,
               sum(l.valor) FILTER (WHERE l.componente = 'NUTRICAO') AS nu,
               sum(l.valor) FILTER (WHERE l.componente IN ('SANIDADE', 'SANIDADE_SERVICO')) AS sa,
               sum(l.valor) FILTER (WHERE l.componente = 'REPRODUCAO') AS re,
               sum(l.valor) FILTER (WHERE l.componente IN ('ESTOQUE', 'PASTO')) AS es,
               sum(l.valor) FILTER (WHERE l.componente = 'MAQUINARIO') AS ma,
               sum(l.valor) FILTER (WHERE l.componente = 'FRETE') AS fr,
               sum(l.valor) FILTER (WHERE l.componente = 'DESPESA') AS de,
               sum(l.valor) AS tot
          FROM public.vw_custo_animal_lancamentos l
          JOIN alvo al0 ON al0.id = l.animal_id
         WHERE l.tenant_id = p_tenant_id
           AND (p_animal_ids IS NULL OR l.animal_id = ANY (p_animal_ids))
           AND NOT (al0.fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < al0.fim_cria)
         GROUP BY l.animal_id
    )
    SELECT al.id,
           COALESCE(s.aq, 0), COALESCE(s.nu, 0), COALESCE(s.sa, 0), COALESCE(s.re, 0) + al.formacao,
           COALESCE(s.es, 0), COALESCE(s.ma, 0), COALESCE(s.fr, 0), COALESCE(s.de, 0),
           COALESCE(s.tot, 0) + al.formacao,
           al.st,
           al.lote,
           upper(coalesce(al.st, '')) IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO')
      FROM alvo al
      LEFT JOIN soma s ON s.aid = al.id;
END
$function$;

CREATE OR REPLACE FUNCTION public.custo_animal_itens(p_tenant_id uuid, p_animal_id uuid)
 RETURNS TABLE(data date, componente text, valor numeric, descricao text, fase text, origem text, origem_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_fim_cria date;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT a.fazenda_id FROM public.animais a WHERE a.id = p_animal_id));

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;

    -- Bezerro nascido: o custo anterior à desmama não entra (D-06), igual a custo_animais_resumo.
    SELECT CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                 AND (a.data_desmama IS NOT NULL OR a.data_nascimento IS NOT NULL)
                THEN COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int) END
      INTO v_fim_cria
      FROM public.animais a WHERE a.id = p_animal_id AND a.tenant_id = p_tenant_id;

    RETURN QUERY
    SELECT l.data, l.componente, l.valor,
           CASE l.componente
               WHEN 'AQUISICAO' THEN 'Compra do animal'
               WHEN 'NUTRICAO' THEN COALESCE((SELECT d.nome FROM public.custos_animal c
                                               JOIN public.dietas d ON d.id = c.dieta_id WHERE c.id = l.origem_id), 'Trato')
               WHEN 'SANIDADE' THEN COALESCE((SELECT COALESCE(s.titulo, s.produto) FROM public.sanidade_animais sa
                                               JOIN public.sanidade s ON s.id = sa.sanidade_id WHERE sa.id = l.origem_id), 'Manejo sanitário')
               WHEN 'SANIDADE_SERVICO' THEN COALESCE((SELECT s.titulo FROM public.sanidade s WHERE s.id = l.origem_id), 'Serviço sanitário')
               WHEN 'REPRODUCAO' THEN COALESCE((SELECT e.tipo_evento FROM public.eventos_reprodutivos e WHERE e.id = l.origem_id), 'Manejo reprodutivo')
               WHEN 'ESTOQUE' THEN COALESCE((SELECT p.nome FROM public.movimentacoes_estoque m
                                              JOIN public.produtos p ON p.id = m.produto_id WHERE m.id = l.origem_id), 'Insumo do estoque')
               WHEN 'MAQUINARIO' THEN 'Maquinário do lote'
               WHEN 'FRETE' THEN 'Frete do lote'
               WHEN 'PASTO' THEN COALESCE(
                    (SELECT 'Manejo do pasto ' || ps.nome FROM public.pasto_manejos pm JOIN public.pastos ps ON ps.id = pm.pasto_id WHERE pm.id = l.origem_id),
                    (SELECT 'Reforma do pasto ' || ps.nome FROM public.reforma_etapas re JOIN public.reformas_pasto rp ON rp.id = re.reforma_id
                       JOIN public.pastos ps ON ps.id = rp.pasto_id WHERE re.id = l.origem_id), 'Pasto') || ' (rateio por UA-dia)'
               WHEN 'DESPESA' THEN COALESCE((SELECT k.nome FROM public.categorias_sistema k WHERE k.id = l.origem_id), 'Despesa sem categoria') || ' (rateio do mês)'
               ELSE l.componente
           END,
           l.fase, l.origem, l.origem_id
      FROM public.vw_custo_animal_lancamentos l
     WHERE l.tenant_id = p_tenant_id AND l.animal_id = p_animal_id
       AND NOT (v_fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < v_fim_cria)
    UNION ALL
    -- custo de formação do bezerro nascido: o mesmo valor que custo_animais_resumo soma
    SELECT COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int),
           'REPRODUCAO'::text, f.valor::numeric, 'Formação do bezerro (até a desmama)'::text, NULL::text, 'animais'::text, a.id
      FROM public.animais a
     CROSS JOIN LATERAL (SELECT public.fn_pecuaria_parametro(p_tenant_id, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id) AS valor) f
     WHERE a.id = p_animal_id AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND a.especie_id = 'bovino' AND f.valor > 0 AND COALESCE(a.valor_compra, 0) <= 0
       AND lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
       AND (COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int) <= public.fn_hoje()
            OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'))
     ORDER BY 1 DESC NULLS LAST, 2;
END
$function$;

CREATE OR REPLACE FUNCTION public.margem_romaneio(p_romaneio uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
DECLARE
    r           public.romaneios%ROWTYPE;
    v_receita   numeric;
    v_total     int := 0;
    v_sem       int := 0;
    v_vend      int := 0;
    v_sem_orig  int := 0;
    v_aquis     numeric := 0;
    v_nut       numeric := 0;
    v_san       numeric := 0;
    v_maq       numeric := 0;
    v_outros    numeric := 0;
    v_custo     numeric := 0;
    v_perdas    numeric := 0;
    v_ids       uuid[];
    v_lotes     jsonb;
BEGIN
    -- Custo e margem são dado financeiro (PCT-04).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o resultado da venda.' USING ERRCODE = '42501';
    END IF;

    SELECT * INTO r FROM public.romaneios WHERE id = p_romaneio;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.';
    END IF;
    v_receita := COALESCE(r.valor_liquido, r.valor_bruto, r.valor_estimado, 0);

    SELECT array_agg(ra.animal_id) INTO v_ids
      FROM public.romaneios_animais ra
      JOIN public.animais a ON a.id = ra.animal_id AND a.tenant_id = r.tenant_id
     WHERE ra.romaneio_id = p_romaneio;

    -- Motor único: o custo do animal é o mesmo do painel, do dossiê e do Financeiro, antes e depois de concluir.
    SELECT COUNT(*),
           COUNT(*) FILTER (WHERE NOT c.e_perda AND c.total <= 0),
           COALESCE(SUM(c.aquisicao), 0),
           COALESCE(SUM(c.nutricao), 0),
           COALESCE(SUM(c.sanidade), 0),
           COALESCE(SUM(c.maquinario + c.frete), 0),
           COALESCE(SUM(c.estoque + c.despesas + c.reproducao), 0),
           COALESCE(SUM(c.total), 0),
           COALESCE(SUM(c.total) FILTER (WHERE c.e_perda), 0)
      INTO v_total, v_sem, v_aquis, v_nut, v_san, v_maq, v_outros, v_custo, v_perdas
      FROM public.custo_animais_resumo(r.tenant_id, COALESCE(v_ids, ARRAY[]::uuid[])) c;

    -- V-11: vendidos sem custo de origem (a margem deles está superestimada)
    SELECT count(*),
           count(*) FILTER (WHERE COALESCE(a.valor_compra, 0) <= 0
                              AND NOT (lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda') AND a.especie_id = 'bovino'
                                       AND public.fn_pecuaria_parametro(r.tenant_id, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id) > 0))
      INTO v_vend, v_sem_orig
      FROM public.animais a
     WHERE a.id = ANY (COALESCE(v_ids, ARRAY[]::uuid[])) AND a.tenant_id = r.tenant_id
       AND upper(coalesce(a.status, '')) NOT IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO');

    -- PCT-15: o resultado do(s) lote(s) de onde os animais saíram (a mesma conta do detalhe do lote e do Financeiro).
    SELECT jsonb_agg(jsonb_build_object(
               'lote_id', x.lid, 'lote_nome', rl->>'lote_nome',
               'custo_arroba_produzida', rl->'custo_arroba_produzida', 'custo_cabeca_dia', rl->'custo_cabeca_dia',
               'margem', rl->'margem', 'margem_arroba', rl->'margem_arroba', 'fechado', rl->'fechado'))
      INTO v_lotes
      FROM (SELECT DISTINCT c.lote_id AS lid
              FROM public.custo_animais_resumo(r.tenant_id, COALESCE(v_ids, ARRAY[]::uuid[])) c
             WHERE c.lote_id IS NOT NULL) x
     CROSS JOIN LATERAL (SELECT public.resultado_lote(x.lid) AS rl) y;

    RETURN jsonb_build_object(
        'lotes', COALESCE(v_lotes, '[]'::jsonb),
        'receita', v_receita,
        'custo_aquisicao', round(v_aquis, 2),
        'margem', v_receita - v_aquis,
        'margem_pct', CASE WHEN v_receita > 0 THEN round((v_receita - v_aquis) / v_receita * 100, 1) END,
        'custo_sanidade', round(v_san, 2),
        'custo_nutricao', round(v_nut, 2),
        'custo_maquinario', round(v_maq, 2),
        'custo_outros', round(v_outros, 2),
        'custo_perdas', round(v_perdas, 2),
        'custo_total', round(v_custo, 2),
        'margem_completa', round(v_receita - v_custo, 2),
        'margem_completa_pct', CASE WHEN v_receita > 0
              THEN round((v_receita - v_custo) / v_receita * 100, 1) END,
        'animais', v_total,
        'animais_sem_custo', v_sem,
        'animais_vendidos', v_vend,
        'animais_sem_origem', v_sem_orig
    );
END
$function$;

-- a lista de animais passa a trazer os campos novos (no fim, para não mexer nas colunas de antes)
create or replace view public.vw_animais_metricas_dashboard with (security_invoker = true) as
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
    (COALESCE(((EXTRACT(year FROM age(now(), (a.data_nascimento)::timestamp with time zone)) * (12)::numeric) + EXTRACT(month FROM age(now(), (a.data_nascimento)::timestamp with time zone))), (0)::numeric))::integer AS computed_age_months,
    COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric) AS computed_weight,
    (COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric) - COALESCE(a.peso_inicial, (0)::numeric)) AS computed_gain,
    ((((now() AT TIME ZONE 'America/Sao_Paulo'::text))::date - COALESCE(a.data_entrada, lc.data_chegada, lc.data_compra,
        CASE
            WHEN ((a.origem)::text ~~* 'nasc%'::text) THEN a.data_nascimento
            ELSE NULL::date
        END, ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date)))::numeric AS computed_days_on_farm,
    COALESCE((g.ganho_kg / (NULLIF(g.dias, 0))::numeric), (0)::numeric) AS computed_gmd,
    f.peso_meta_abate,
        CASE
            WHEN (COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric) >= COALESCE(f.peso_meta_abate, (500)::numeric)) THEN (0)::numeric
            WHEN ((g.ganho_kg / (NULLIF(g.dias, 0))::numeric) > (0)::numeric) THEN ((COALESCE(f.peso_meta_abate, (500)::numeric) - COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric)) / (g.ganho_kg / (NULLIF(g.dias, 0))::numeric))
            ELSE NULL::numeric
        END AS computed_dias_abate,
        CASE
            WHEN (COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric) >= COALESCE(f.peso_meta_abate, (500)::numeric)) THEN ((now() AT TIME ZONE 'America/Sao_Paulo'::text))::date
            WHEN ((g.ganho_kg / (NULLIF(g.dias, 0))::numeric) > (0)::numeric) THEN (((now() AT TIME ZONE 'America/Sao_Paulo'::text))::date + (((COALESCE(f.peso_meta_abate, (500)::numeric) - COALESCE(a.peso_atual, a.peso_inicial, (0)::numeric)) / (g.ganho_kg / (NULLIF(g.dias, 0))::numeric)))::integer)
            ELSE NULL::date
        END AS data_estimada_abate,
    a.nome,
    a.castrado,
    a.data_nascimento_estimada,
    a.categoria_manual,
    (COALESCE(p.partos, (0)::bigint))::integer AS partos,
    car.liberacao AS carencia_abate_ate,
    (car.liberacao IS NOT NULL) AS em_carencia_abate,
    COALESCE(a.data_entrada, lc.data_chegada, lc.data_compra,
        CASE
            WHEN ((a.origem)::text ~~* 'nasc%'::text) THEN a.data_nascimento
            ELSE NULL::date
        END, ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date) AS data_entrada,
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
    a.foto_url,
    a.especie_id,
    a.tipo_id,
    a.funcao,
    a.registro_associacao,
    a.responsavel
   FROM (((((animais a
     LEFT JOIN fazendas f ON ((a.fazenda_id = f.id)))
     LEFT JOIN lotes_compra lc ON ((lc.id = a.lote_compra_id)))
     LEFT JOIN LATERAL ( SELECT x.ganho_kg,
            x.dias,
            x.data_ini,
            x.data_fim
           FROM fn_gmd_animais(a.tenant_id, ARRAY[a.id]) x(animal_id, ganho_kg, dias, data_ini, data_fim)) g ON (true))
     LEFT JOIN LATERAL ( SELECT count(*) AS partos
           FROM eventos_reprodutivos er
          WHERE ((er.animal_id = a.id) AND (er.tenant_id = a.tenant_id) AND (er.deleted_at IS NULL) AND (lower(er.tipo_evento) = 'parto'::text) AND (COALESCE(lower(er.status), 'completed'::text) <> ALL (ARRAY['cancelled'::text, 'draft'::text])))) p ON (true))
     LEFT JOIN ( SELECT c.animal_id,
            max(c.liberacao) AS liberacao
           FROM fn_animais_em_carencia_abate(NULL::uuid, NULL::date) c(animal_id, liberacao, manejo)
          GROUP BY c.animal_id) car ON ((car.animal_id = a.id)))
  WHERE (a.deleted_at IS NULL);

notify pgrst, 'reload schema';
