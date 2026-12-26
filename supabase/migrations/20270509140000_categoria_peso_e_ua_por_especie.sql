-- Etapa 1, parte 4 das criações: categoria, meta de peso e UA seguem a espécie do animal.
-- Os nomes e os números dos bovinos são os que já estavam escritos nas funções: nada muda para quem usa.
-- Uma UA continua valendo 450 kg para todas as espécies; o que muda por espécie é o peso presumido de quem nunca foi pesado.

do $guarda$
declare
  r record;
begin
  for r in select * from (values
    ('public.rpc_importar_animais(uuid,uuid,jsonb)', 'cc2a8331e6f6e8ec3ff93388c93a9ff8'),
    ('public.reproducao_criar_cria(uuid,uuid,jsonb,text)', 'f2b801cf1b0577ec8a0f44538e3e4e14'),
    ('public.reproducao_registrar_crias(uuid,uuid,jsonb,boolean,text)', '2b53b4f1cd399e040e2eea3e2b02a804'),
    ('public.recalcular_fase_reprodutiva(uuid,uuid)', '041ce32ea72a018bc034e10c3f2bf726'),
    ('public.get_painel_executivo(uuid,uuid[])', '21b450cb094a459a77928e39092fc44f'),
    ('public.get_paddock_lotation_summary(uuid,uuid)', '1e7096d6b63dacc30fd6d2a0c5e9129c'),
    ('public.get_sanitary_coverage(uuid,uuid)', '2106534714adbf01110f9c76eeb9a6e2'),
    ('public.indicadores_historico(text,uuid)', '76a27456be09fa45e6b7f2ce34dd6ddf'),
    ('public.get_lot_weight_performance(uuid,uuid,uuid)', '7e387989b35cbe16559f9012a722136b'),
    ('public.fn_categoria_animal(text,date,boolean,integer,text,numeric,numeric,numeric,date)', 'fa6cfbeb92887f3c2993d01d769edee8'),
    ('public.fn_categoria_calculavel(text)', 'c03a750acbc7debdb26d77f64751c50d'),
    ('public.fn_categoria_do_animal(animais)', '1aa3fb54b72280e16e4488e170d12e88'),
    ('public.trg_animal_categoria()', '51006770b546e53684c3f4d53d318140'),
    ('public.fn_atualizar_categorias()', '649c90fcf6ea9c6c5805e7f5724b91b8')
  ) x(funcao, esperado) loop
    if md5(pg_get_functiondef(r.funcao::regprocedure)) <> r.esperado then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.funcao;
    end if;
  end loop;
  for r in select * from (values
    ('public.vw_pasto_ocupacao', 'd18de0c89c31458b0a6fe54604690b5f'),
    ('public.vw_pasto_custo_animal', 'a2067814f5c507dce75ad554eae69d08'),
    ('public.vw_custo_despesa_animal', '11246a09a2591792ceddbc5278747377'),
    ('public.vw_animais_metricas_dashboard', 'b1bf57c6f5c5fcdd1bf2c4ab1810e433')
  ) x(visao, esperado) loop
    if md5(pg_get_viewdef(r.visao::regclass, true)) <> r.esperado then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.visao;
    end if;
  end loop;
end
$guarda$;

alter table public.especies
  add column cria_max_meses integer,
  add column jovem_max_meses integer,
  add column matriz_idade_meses integer,
  add column peso_terminado_kg numeric,
  add column peso_terminado_femea_kg numeric,
  add column peso_sem_pesagem_kg numeric;
update public.especies set cria_max_meses = 12, jovem_max_meses = 24, matriz_idade_meses = 36, peso_terminado_kg = 500, peso_terminado_femea_kg = 440, peso_sem_pesagem_kg = 450 where id = 'bovino';
alter table public.especies
  alter column cria_max_meses set not null,
  alter column jovem_max_meses set not null,
  alter column matriz_idade_meses set not null,
  alter column peso_terminado_kg set not null,
  alter column peso_terminado_femea_kg set not null,
  alter column peso_sem_pesagem_kg set not null,
  add constraint especies_categoria_validas check (
    cria_max_meses > 0 and cria_max_meses < jovem_max_meses and matriz_idade_meses >= cria_max_meses
    and peso_terminado_kg > 0 and peso_terminado_femea_kg > 0 and peso_sem_pesagem_kg > 0);

-- Meta de peso por raça; sem ela vale a da espécie.
alter table public.especies_racas
  add column peso_terminado_kg numeric check (peso_terminado_kg > 0),
  add column peso_terminado_femea_kg numeric check (peso_terminado_femea_kg > 0),
  add constraint especies_racas_metas_juntas check ((peso_terminado_kg is null) = (peso_terminado_femea_kg is null));
update public.especies_racas r set peso_terminado_kg = x.macho, peso_terminado_femea_kg = x.femea
  from (values
    ('bovino', 'Nelore', 480, 420),
    ('bovino', 'Brangus', 510, 450),
    ('bovino', 'Angus', 520, 460),
    ('bovino', 'Brahman', 500, 430),
    ('bovino', 'Simental', 540, 470),
    ('bovino', 'Limousin', 530, 460),
    ('bovino', 'Hereford', 510, 450),
    ('bovino', 'Gir', 470, 400),
    ('bovino', 'Guzerá', 480, 410),
    ('bovino', 'Girolando', 450, 380)
  ) x(especie_id, raca, macho, femea)
 where r.especie_id = x.especie_id and r.raca = x.raca;

-- Nome que cada espécie dá a cada papel no rebanho. "reconhece" acha também o que foi digitado parecido (Vaca de descarte).
create table public.especies_categorias (
  especie_id text not null references public.especies (id),
  papel text not null check (papel in ('cria_macho', 'cria_femea', 'jovem_inteiro', 'jovem_castrado', 'jovem_femea',
                                       'matriz', 'reprodutor', 'terminado', 'magro', 'adulto')),
  nome text not null,
  reconhece text not null,
  ua_sem_pesagem numeric not null check (ua_sem_pesagem > 0),
  primary key (especie_id, papel)
);
comment on table public.especies_categorias is 'Categorias por espécie. Igual a src/constants/especies.ts (CATEGORIAS_POR_ESPECIE); muda só por migration.';
insert into public.especies_categorias (especie_id, papel, nome, reconhece, ua_sem_pesagem) values
  ('bovino', 'cria_macho', 'Bezerro', '^bezerr', 0.3),
  ('bovino', 'cria_femea', 'Bezerra', '^bezerr', 0.3),
  ('bovino', 'jovem_inteiro', 'Garrote', '^garrote', 0.6),
  ('bovino', 'jovem_castrado', 'Novilho', '^novilh', 0.6),
  ('bovino', 'jovem_femea', 'Novilha', '^novilh', 0.6),
  ('bovino', 'matriz', 'Vaca', '^(vaca|matriz)', 1),
  ('bovino', 'reprodutor', 'Touro', '^touro', 1.25),
  ('bovino', 'terminado', 'Boi Gordo', '^boi gordo', 1),
  ('bovino', 'magro', 'Boi Magro', '^boi magro', 1),
  ('bovino', 'adulto', 'Boi', '^boi$', 1);
alter table public.especies_categorias enable row level security;
revoke all on table public.especies_categorias from public, anon, authenticated;
grant select on table public.especies_categorias to authenticated, service_role;
create policy especies_categorias_leitura on public.especies_categorias for select to authenticated using (true);

create function public.fn_nome_da_categoria(p_especie text, p_papel text)
 returns text
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  select c.nome from public.especies_categorias c where c.especie_id = p_especie and c.papel = p_papel
$function$;

-- UA de quem nunca foi pesado: pela categoria; sem categoria conhecida, pelo peso presumido da espécie.
create function public.fn_ua_sem_pesagem(p_especie text, p_categoria text)
 returns numeric
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  select coalesce(
    (select c.ua_sem_pesagem from public.especies_categorias c
      where c.especie_id = p_especie and p_categoria ~* c.reconhece order by c.papel limit 1),
    (select e.peso_sem_pesagem_kg / 450.0 from public.especies e where e.id = p_especie))
$function$;

-- Categoria pela idade, sexo, castração, partos e peso, com o nome da espécie. Espécie sem categorias devolve nulo.
create function public.fn_categoria_animal(p_especie text, p_sexo text, p_nascimento date, p_castrado boolean, p_partos integer, p_finalidade text, p_peso numeric, p_peso_terminado numeric, p_idade_matriz numeric, p_em date)
 returns text
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  SELECT c.nome
    FROM public.especies e
   CROSS JOIN LATERAL (SELECT CASE WHEN p_nascimento IS NOT NULL THEN greatest(0,
          (extract(year FROM age(p_em, p_nascimento)) * 12 + extract(month FROM age(p_em, p_nascimento)))::int)
        END AS meses) i
    JOIN public.especies_categorias c ON c.especie_id = e.id AND c.papel = CASE
      WHEN upper(p_sexo) = 'M' THEN
        CASE
          WHEN i.meses IS NULL THEN CASE WHEN coalesce(p_peso, 0) >= p_peso_terminado THEN 'terminado' END
          WHEN i.meses <= e.cria_max_meses THEN 'cria_macho'
          WHEN i.meses <= e.jovem_max_meses THEN CASE WHEN coalesce(p_castrado, false) THEN 'jovem_castrado' ELSE 'jovem_inteiro' END
          WHEN NOT coalesce(p_castrado, false) AND lower(coalesce(p_finalidade, '')) LIKE 'reprod%' THEN 'reprodutor'
          WHEN coalesce(p_peso, 0) >= p_peso_terminado THEN 'terminado'
          ELSE 'magro'
        END
      WHEN upper(p_sexo) = 'F' THEN
        CASE
          WHEN coalesce(p_partos, 0) > 0 THEN 'matriz'
          WHEN i.meses IS NULL THEN NULL
          WHEN i.meses > p_idade_matriz THEN 'matriz'
          WHEN i.meses <= e.cria_max_meses THEN 'cria_femea'
          ELSE 'jovem_femea'
        END
    END
   WHERE e.id = p_especie
$function$;

create function public.fn_categoria_calculavel(p_especie text, p_categoria text)
 returns boolean
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  SELECT coalesce(btrim(p_categoria), '') = ''
      OR EXISTS (SELECT 1 FROM public.especies_categorias c WHERE c.especie_id = p_especie AND c.nome = btrim(p_categoria))
$function$;

-- Peso do boi gordo e idade de vaca das Configurações são do gado; as outras espécies usam o padrão da tabela.
CREATE OR REPLACE FUNCTION public.fn_categoria_do_animal(a animais)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT public.fn_categoria_animal(
    a.especie_id, a.sexo, a.data_nascimento, a.castrado, a.numero_partos, a.finalidade,
    coalesce(nullif(a.peso_atual, 0), a.peso_inicial),
    CASE WHEN a.especie_id = 'bovino' THEN public.fn_pecuaria_parametro(a.tenant_id, 'pesoBoiGordo', 200, 1500, e.peso_terminado_kg, a.fazenda_id)
         ELSE e.peso_terminado_kg END,
    CASE WHEN a.especie_id = 'bovino' THEN public.fn_pecuaria_parametro(a.tenant_id, 'idadeVaca', 6, 120, e.matriz_idade_meses, a.fazenda_id)
         ELSE e.matriz_idade_meses END,
    (now() AT TIME ZONE 'America/Sao_Paulo')::date)
  FROM public.especies e WHERE e.id = a.especie_id
$function$;

CREATE OR REPLACE FUNCTION public.trg_animal_categoria()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_calc text;
BEGIN
  IF coalesce(NEW.categoria_manual, false) OR NOT public.fn_categoria_calculavel(NEW.especie_id, NEW.categoria) THEN
    RETURN NEW;
  END IF;
  v_calc := public.fn_categoria_do_animal(NEW);
  IF v_calc IS NOT NULL THEN
    NEW.categoria := v_calc;
  END IF;
  RETURN NEW;
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_atualizar_categorias()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_n integer;
BEGIN
  UPDATE public.animais a
     SET categoria = public.fn_categoria_do_animal(a)
   WHERE a.deleted_at IS NULL
     AND a.status IN ('ATIVO', 'QUARENTENA')
     AND NOT coalesce(a.categoria_manual, false)
     AND public.fn_categoria_calculavel(a.especie_id, a.categoria)
     AND public.fn_categoria_do_animal(a) IS NOT NULL
     AND a.categoria IS DISTINCT FROM public.fn_categoria_do_animal(a);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END
$function$;

CREATE OR REPLACE FUNCTION public.rpc_importar_animais(p_tenant_id uuid, p_fazenda_id uuid, p_linhas jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_n       int;
    v_erros   jsonb;
    v_vagas   jsonb;
    v_imp     int := 0;
    v_id      uuid;
    v_faz     uuid;
    v_cat     text;
    v_recalc  int := 0;
    v_created timestamptz;
    v_pasto   uuid;
    v_ent     date;
    v_mov     date;
    v_sem_pasto int := 0;
    r         record;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para importar animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_fazenda_id IS NULL THEN
        RAISE EXCEPTION 'Selecione uma fazenda para importar os animais.' USING ERRCODE = 'P0001';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Fazenda inválida para este usuário.' USING ERRCODE = 'P0001';
    END IF;
    IF p_linhas IS NULL OR jsonb_typeof(p_linhas) <> 'array' OR jsonb_array_length(p_linhas) = 0 THEN
        RAISE EXCEPTION 'Nenhuma linha para importar.' USING ERRCODE = 'P0001';
    END IF;
    v_n := jsonb_array_length(p_linhas);
    IF v_n > 500 THEN
        RAISE EXCEPTION 'Envie no máximo 500 linhas por chamada (recebidas: %).', v_n USING ERRCODE = 'P0001';
    END IF;

    -- ── Passo 1: valida tudo sem gravar ────────────────────────────────────────
    WITH l AS (
        SELECT x.*, count(*) OVER (PARTITION BY upper(btrim(x.brinco))) AS repetido
          FROM jsonb_to_recordset(p_linhas) AS x(
                linha int, brinco text, brinco_eletronico text, sexo text, raca text,
                data_nascimento date, peso_atual numeric, data_pesagem date, categoria text,
                lote_id uuid, pasto_id uuid, mae_brinco text, pai_brinco text, origem text,
                valor_compra numeric, observacao text, data_entrada date, castrado text,
                nome text, finalidade text, pelagem text, id_oficial text, status text)
    ), e AS (
        SELECT l.linha, l.brinco, 'Brinco obrigatório.' AS erro
          FROM l WHERE nullif(btrim(l.brinco), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco muito longo (máximo 40 caracteres).'
          FROM l WHERE length(btrim(l.brinco)) > 40
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco repetido neste lote de linhas.'
          FROM l WHERE nullif(btrim(l.brinco), '') IS NOT NULL AND l.repetido > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal vivo com este brinco nesta fazenda.'
          FROM l WHERE nullif(btrim(l.brinco), '') IS NOT NULL
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                          /*pct13-brinco*/ AND a.fazenda_id IS NOT DISTINCT FROM p_fazenda_id
                          AND a.status IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO', 'A_CHEGAR')
                          AND upper(btrim(a.brinco)) = upper(btrim(l.brinco)))
        UNION ALL
        SELECT l.linha, l.brinco, 'Sexo inválido (use M ou F).'
          FROM l WHERE l.sexo IS NULL OR upper(btrim(l.sexo)) NOT IN ('M', 'F')
        UNION ALL
        SELECT l.linha, l.brinco, 'Raça obrigatória.'
          FROM l WHERE nullif(btrim(l.raca), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de nascimento no futuro.'
          FROM l WHERE l.data_nascimento > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Peso fora da faixa aceita (5 a 1500 kg).'
          FROM l WHERE l.peso_atual IS NOT NULL AND (l.peso_atual < 5 OR l.peso_atual > 1500)
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem no futuro.'
          FROM l WHERE l.data_pesagem > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de entrada no futuro.'
          FROM l WHERE l.data_entrada > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de entrada anterior ao nascimento.'
          FROM l WHERE l.data_entrada IS NOT NULL AND l.data_nascimento IS NOT NULL
           AND l.data_entrada < l.data_nascimento
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem anterior à data de entrada.'
          FROM l WHERE l.data_entrada IS NOT NULL AND l.data_pesagem IS NOT NULL
           AND l.data_pesagem < l.data_entrada
        UNION ALL
        SELECT l.linha, l.brinco, 'Fêmea não pode ser marcada como castrada.'
          FROM l WHERE upper(btrim(coalesce(l.castrado, ''))) IN ('S', 'SIM', '1', 'TRUE')
           AND upper(btrim(coalesce(l.sexo, ''))) = 'F'
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem anterior ao nascimento.'
          FROM l WHERE l.data_pesagem IS NOT NULL AND l.data_nascimento IS NOT NULL
           AND l.data_pesagem < l.data_nascimento
        UNION ALL
        SELECT l.linha, l.brinco, 'Valor de compra negativo.'
          FROM l WHERE l.valor_compra < 0
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco eletrônico (RFID) deve ter 15 dígitos.'
          FROM l WHERE nullif(btrim(l.brinco_eletronico), '') IS NOT NULL
           AND length(regexp_replace(l.brinco_eletronico, '\D', '', 'g')) <> 15
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco eletrônico (RFID) repetido neste lote de linhas.'
          FROM l WHERE length(regexp_replace(coalesce(l.brinco_eletronico, ''), '\D', '', 'g')) = 15
           AND (SELECT count(*) FROM l l2
                 WHERE regexp_replace(coalesce(l2.brinco_eletronico, ''), '\D', '', 'g')
                     = regexp_replace(l.brinco_eletronico, '\D', '', 'g')) > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal com este brinco eletrônico (RFID) no rebanho.'
          FROM l WHERE length(regexp_replace(coalesce(l.brinco_eletronico, ''), '\D', '', 'g')) = 15
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                          AND regexp_replace(coalesce(a.brinco_eletronico, ''), '\D', '', 'g')
                            = regexp_replace(l.brinco_eletronico, '\D', '', 'g'))
        UNION ALL
        SELECT l.linha, l.brinco, 'Lote não encontrado, encerrado ou de outra fazenda.'
          FROM l WHERE l.lote_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.lotes lt
                            WHERE lt.id = l.lote_id AND lt.tenant_id = p_tenant_id AND lt.deleted_at IS NULL
                              AND upper(coalesce(lt.status, 'ATIVO')) IN ('ATIVO', 'PENDENTE')
                              AND (lt.fazenda_id IS NULL OR lt.fazenda_id = p_fazenda_id))
        UNION ALL
        SELECT l.linha, l.brinco, 'Status inválido (use ATIVO ou QUARENTENA).'
          FROM l WHERE nullif(btrim(l.status), '') IS NOT NULL AND upper(btrim(l.status)) NOT IN ('ATIVO', 'QUARENTENA')
        UNION ALL
        SELECT l.linha, l.brinco, 'Número oficial repetido neste lote de linhas.'
          FROM l WHERE nullif(btrim(l.id_oficial), '') IS NOT NULL
           AND (SELECT count(*) FROM l l2 WHERE btrim(l2.id_oficial) = btrim(l.id_oficial)) > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal com este número oficial no rebanho.'
          FROM l WHERE nullif(btrim(l.id_oficial), '') IS NOT NULL
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND btrim(a.id_oficial) = btrim(l.id_oficial))
        UNION ALL
        SELECT l.linha, l.brinco, 'O lote aceita apenas ' || CASE WHEN upper(lt.sexo_permitido) = 'MACHO' THEN 'machos' ELSE 'fêmeas' END || '.'
          FROM l JOIN public.lotes lt ON lt.id = l.lote_id AND lt.tenant_id = p_tenant_id
         WHERE upper(coalesce(lt.sexo_permitido, 'MISTO')) IN ('MACHO', 'FEMEA')
           AND upper(left(lt.sexo_permitido, 1)) <> upper(left(btrim(coalesce(l.sexo, '')), 1))
           AND NOT (nullif(btrim(l.mae_brinco), '') IS NOT NULL AND l.data_nascimento IS NOT NULL /*lote2-ao-pe*/
                    AND l.data_nascimento > (now() AT TIME ZONE 'America/Sao_Paulo')::date - interval '8 months')
        UNION ALL
        SELECT l.linha, l.brinco, 'Capacidade do lote excedida (' || lt.capacidade || ' cabeças).'
          FROM l JOIN public.lotes lt ON lt.id = l.lote_id AND lt.tenant_id = p_tenant_id
         WHERE coalesce(lt.capacidade, 0) > 0
           AND (SELECT count(*) FROM public.animais a
                 WHERE a.tenant_id = p_tenant_id AND a.lote_id = lt.id AND a.deleted_at IS NULL
                   AND a.status NOT IN ('ABATIDO', 'MORTO', 'VENDIDO'))
             + (SELECT count(*) FROM l l2 WHERE l2.lote_id = lt.id) > lt.capacidade
        UNION ALL
        SELECT l.linha, l.brinco, 'O lote exige número oficial ou brinco eletrônico.'
          FROM l JOIN public.lotes lt ON lt.id = l.lote_id AND lt.tenant_id = p_tenant_id
         WHERE coalesce(lt.exige_rastreabilidade, false)
           AND nullif(btrim(l.brinco_eletronico), '') IS NULL AND nullif(btrim(l.id_oficial), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Pasto não encontrado ou de outra fazenda.'
          FROM l WHERE l.pasto_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.pastos ps
                            WHERE ps.id = l.pasto_id AND ps.tenant_id = p_tenant_id AND ps.deleted_at IS NULL
                              AND (ps.fazenda_id IS NULL OR ps.fazenda_id = p_fazenda_id))
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object('linha', e.linha, 'brinco', e.brinco, 'erro', e.erro)
                              ORDER BY e.linha), '[]'::jsonb)
      INTO v_erros
      FROM e;

    IF jsonb_array_length(v_erros) > 0 THEN
        RETURN jsonb_build_object('ok', false, 'importados', 0, 'erros', v_erros);
    END IF;

    -- ── Limite do plano ────────────────────────────────────────────────────────
    v_vagas := public.fn_animais_vagas(p_tenant_id);
    IF v_vagas ? 'vagas' AND (v_vagas->>'vagas')::int < v_n THEN
        RETURN jsonb_build_object(
            'ok', false,
            'importados', 0,
            'codigo', 'LIMITE_PLANO',
            'limite', (v_vagas->>'limite')::int,
            'usados', (v_vagas->>'usados')::int,
            'vagas', (v_vagas->>'vagas')::int,
            'erros', '[]'::jsonb
        );
    END IF;

    -- ── Passo 2: grava ─────────────────────────────────────────────────────────
    FOR r IN
        SELECT x.*
          FROM jsonb_to_recordset(p_linhas) AS x(
                linha int, brinco text, brinco_eletronico text, sexo text, raca text,
                data_nascimento date, peso_atual numeric, data_pesagem date, categoria text,
                lote_id uuid, pasto_id uuid, mae_brinco text, pai_brinco text, origem text,
                valor_compra numeric, observacao text, data_entrada date, castrado text,
                nome text, finalidade text, pelagem text, id_oficial text, status text, categoria_fixa boolean, implantacao boolean)
         ORDER BY x.linha
    LOOP
        BEGIN
            v_created := now(); /*pct20-entrada: created_at não é mais falsificado*/
            -- sem pasto na planilha o animal vai para o pasto do lote, se ele puder receber animais
            v_pasto := r.pasto_id;
            IF v_pasto IS NULL AND r.lote_id IS NOT NULL THEN
                SELECT ps.id INTO v_pasto
                  FROM public.lotes lt JOIN public.pastos ps ON ps.id = lt.pasto_id
                 WHERE lt.id = r.lote_id AND lt.tenant_id = p_tenant_id AND ps.tenant_id = p_tenant_id AND ps.deleted_at IS NULL
                   AND (ps.fazenda_id IS NULL OR ps.fazenda_id = p_fazenda_id)
                   AND ps.status IS DISTINCT FROM 'em_reforma'
                   AND coalesce(public.pasto_carencia_fim(ps.data_ultima_fertilizacao, ps.carencia_ate,
                            coalesce(ps.adubacao_carencia_dias, public.fn_carencia_adubacao_dias(ps.tenant_id))), v_hoje) <= v_hoje;
                IF v_pasto IS NULL AND EXISTS (SELECT 1 FROM public.lotes lt WHERE lt.id = r.lote_id AND lt.pasto_id IS NOT NULL) THEN
                    v_sem_pasto := v_sem_pasto + 1;
                END IF;
            END IF;

            INSERT INTO public.animais
                (tenant_id, fazenda_id, lote_id, pasto_id, brinco, brinco_eletronico, sexo, raca,
                 data_nascimento, peso_inicial, peso_atual, categoria, categoria_manual,
                 mae_brinco, pai_brinco, origem, valor_compra, observacao, status,
                 especie_id, aptidao_id, created_at, data_entrada, castrado,
                 nome, finalidade, pelagem, id_oficial, implantacao, implantacao_em)
            VALUES
                (p_tenant_id, p_fazenda_id, r.lote_id, v_pasto, btrim(r.brinco),
                 nullif(btrim(r.brinco_eletronico), ''), upper(btrim(r.sexo)), btrim(r.raca),
                 r.data_nascimento, r.peso_atual, r.peso_atual,
                 nullif(btrim(r.categoria), ''),
                 nullif(btrim(r.categoria), '') IS NOT NULL
                 AND (coalesce(r.categoria_fixa, false)
                      OR NOT public.fn_categoria_calculavel('bovino', r.categoria)
                      OR (btrim(r.categoria) IN ('Touro', 'Vaca')
                          AND (r.data_nascimento IS NULL OR r.data_nascimento < (v_hoje - interval '12 months')::date))
                      OR (btrim(r.categoria) = 'Novilha'
                          AND r.data_nascimento < (v_hoje - make_interval(months => public.fn_pecuaria_parametro(p_tenant_id, 'idadeVaca', 6, 120, 36, p_fazenda_id)::int))::date)),
                 nullif(btrim(r.mae_brinco), ''), nullif(btrim(r.pai_brinco), ''),
                 CASE
                   WHEN upper(coalesce(r.origem, '')) ~ '^(COMPRA|COMPRADO)' THEN 'Comprado'
                   WHEN upper(coalesce(r.origem, '')) ~ '^(NASC|CRIA)' THEN 'Nascido'
                   WHEN upper(coalesce(r.origem, '')) ~ '^DOA' THEN 'Doação'
                   ELSE 'Outro'
                 END, r.valor_compra,
                 nullif(btrim(r.observacao), ''), coalesce(nullif(upper(btrim(r.status)), ''), 'ATIVO'), 'bovino', 'corte', v_created,
                 coalesce(r.data_entrada,
                          CASE WHEN upper(coalesce(r.origem, '')) LIKE 'NASC%' THEN r.data_nascimento END,
                          r.data_pesagem, v_hoje),
                 upper(btrim(coalesce(r.castrado, ''))) IN ('S', 'SIM', '1', 'TRUE'),
                 nullif(btrim(r.nome), ''), nullif(btrim(r.finalidade), ''), nullif(btrim(r.pelagem), ''),
                 nullif(btrim(r.id_oficial), ''), coalesce(r.implantacao, false), CASE WHEN r.implantacao THEN v_hoje END)
            RETURNING id, fazenda_id, categoria, data_entrada INTO v_id, v_faz, v_cat, v_ent;
            IF nullif(btrim(r.categoria), '') IS NOT NULL AND v_cat IS DISTINCT FROM btrim(r.categoria) THEN
                v_recalc := v_recalc + 1;
            END IF;

            -- Histórico de movimentação e ocupação do pasto (antes a importação não deixava rastro)
            IF r.lote_id IS NOT NULL THEN
                -- no lote desde a entrada na fazenda (ou desde a abertura do lote, se ele é mais novo que o animal)
                SELECT least(v_hoje, greatest(v_ent, lt.data_inicio)) INTO v_mov FROM public.lotes lt WHERE lt.id = r.lote_id;
                INSERT INTO public.historico_movimentacao_animal
                    (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
                     motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
                VALUES (p_tenant_id, v_faz, v_id, NULL, r.lote_id,
                        CASE WHEN coalesce(v_mov, v_hoje) >= v_hoje THEN now() ELSE (v_mov + time '12:00') AT TIME ZONE 'America/Sao_Paulo' END,
                        'Importação de rebanho',
                        false, false, auth.uid(), NULL);
            END IF;
            IF v_pasto IS NOT NULL THEN
                INSERT INTO public.pasto_movimentacoes
                    (tenant_id, fazenda_id, animal_id, pasto_origem_id, pasto_destino_id, data_entrada, motivo, user_id)
                VALUES (p_tenant_id, v_faz, v_id, NULL, v_pasto, v_hoje, 'Importação de rebanho', auth.uid());
            END IF;

            IF r.peso_atual IS NOT NULL THEN
                INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, tipo, observacao)
                VALUES (p_tenant_id, v_faz, v_id, r.peso_atual, coalesce(r.data_pesagem, v_hoje), 'ENTRADA',
                        'Pesagem inicial — importação de rebanho');
            END IF;

            v_imp := v_imp + 1;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Linha % (brinco %): %', r.linha, r.brinco, SQLERRM USING ERRCODE = 'P0001';
        END;
    END LOOP;

    RETURN jsonb_build_object('ok', true, 'importados', v_imp, 'categorias_ajustadas', v_recalc, 'sem_pasto_do_lote', v_sem_pasto, 'erros', '[]'::jsonb);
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
        v_base := 'BZ-' || v_mae.brinco || '-' || to_char(v_ev.data_evento, 'YY');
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
            v_raca := 'Cruzado (corte)';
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

CREATE OR REPLACE FUNCTION public.reproducao_registrar_crias(p_evento_id uuid, p_tenant_id uuid, p_crias jsonb, p_cadastrar boolean DEFAULT true, p_touro text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ev     RECORD;
    v_r      RECORD;
    v_c      jsonb;
    v_vivas  int := 0;
    v_mortas int := 0;
    v_peso   numeric;
    v_sexo   text;
    v_brinco text;
    v_id     uuid;
    v_lista  text;
BEGIN
    SELECT id, resultado, data_evento, (public.fn_regras_do_animal(animal_id)).peso_nascer_max_kg AS peso_max INTO v_ev
      FROM eventos_reprodutivos WHERE id = p_evento_id AND tenant_id = p_tenant_id;

    SELECT string_agg(brinco, ', ' ORDER BY brinco) INTO v_lista
      FROM animais WHERE parto_evento_id = p_evento_id AND tenant_id = p_tenant_id AND deleted_at IS NULL;
    IF v_lista IS NOT NULL AND v_ev.resultado IN ('Aborto', 'Natimorto') THEN
        RAISE EXCEPTION 'Este parto tem cria viva cadastrada (%). Exclua o parto e lance de novo se a cria não nasceu viva.', v_lista;
    END IF;

    -- Data do parto corrigida: nascimento e peso ao nascer acompanham.
    FOR v_r IN SELECT id, data_nascimento FROM animais
                WHERE parto_evento_id = p_evento_id AND tenant_id = p_tenant_id AND deleted_at IS NULL
                  AND data_nascimento <> v_ev.data_evento LOOP
        UPDATE animais SET data_nascimento = v_ev.data_evento WHERE id = v_r.id;
        UPDATE pesagens SET data_pesagem = v_ev.data_evento
         WHERE animal_id = v_r.id AND deleted_at IS NULL AND observacao = 'Peso ao nascer' AND data_pesagem = v_r.data_nascimento;
    END LOOP;

    IF v_ev.resultado = 'Aborto' THEN
        UPDATE eventos_reprodutivos SET crias_vivas = 0, crias_mortas = 0 WHERE id = p_evento_id;
        RETURN;
    END IF;
    IF p_crias IS NULL THEN
        IF v_ev.resultado = 'Natimorto' THEN
            UPDATE eventos_reprodutivos SET crias_vivas = 0, crias_mortas = COALESCE(NULLIF(crias_mortas, 0), 1) WHERE id = p_evento_id;
        END IF;
        RETURN;
    END IF;
    IF jsonb_array_length(p_crias) NOT BETWEEN 1 AND 4 THEN
        RAISE EXCEPTION 'Informe de 1 a 4 crias no parto.';
    END IF;

    FOR v_c IN SELECT * FROM jsonb_array_elements(p_crias) LOOP
        IF v_ev.resultado = 'Natimorto' OR NOT COALESCE((v_c->>'vivo')::boolean, true) THEN
            IF NULLIF(v_c->>'animal_id', '') IS NOT NULL THEN
                RAISE EXCEPTION 'A cria já está cadastrada como viva. Se ela morreu depois, dê baixa por morte no rebanho.';
            END IF;
            v_mortas := v_mortas + 1;
            CONTINUE;
        END IF;
        v_vivas := v_vivas + 1;
        v_peso := NULLIF(v_c->>'peso_nascimento', '')::numeric;
        IF v_peso IS NOT NULL AND (v_peso <= 0 OR v_peso > v_ev.peso_max) THEN
            RAISE EXCEPTION 'Peso ao nascer inválido (0 a % kg).', v_ev.peso_max;
        END IF;
        v_brinco := NULLIF(btrim(COALESCE(v_c->>'brinco', '')), '');
        v_sexo := CASE WHEN v_c->>'sexo' ILIKE 'F%' THEN 'F' ELSE 'M' END;

        v_id := NULL;
        SELECT id INTO v_id FROM animais
         WHERE parto_evento_id = p_evento_id AND tenant_id = p_tenant_id AND deleted_at IS NULL
           AND (id = NULLIF(v_c->>'animal_id', '')::uuid OR upper(btrim(brinco)) = upper(v_brinco))
         ORDER BY (id = NULLIF(v_c->>'animal_id', '')::uuid) DESC NULLS LAST LIMIT 1;

        IF v_id IS NOT NULL THEN
            IF v_brinco IS NOT NULL AND public.fn_brinco_ocupado(
                   p_tenant_id, (SELECT fazenda_id FROM animais WHERE id = v_id), v_brinco, v_id) THEN
                RAISE EXCEPTION 'O brinco % já está em uso por outro animal. Informe outro brinco para a cria.', v_brinco;
            END IF;
            UPDATE animais
               SET brinco = COALESCE(v_brinco, brinco),
                   sexo = v_sexo,
                   categoria = CASE WHEN categoria IN (public.fn_nome_da_categoria(especie_id, 'cria_macho'), public.fn_nome_da_categoria(especie_id, 'cria_femea'))
                                    THEN public.fn_nome_da_categoria(especie_id, CASE WHEN v_sexo = 'F' THEN 'cria_femea' ELSE 'cria_macho' END) ELSE categoria END,
                   peso_inicial = COALESCE(v_peso, peso_inicial),
                   peso_atual = CASE WHEN peso_atual IS NOT DISTINCT FROM peso_inicial THEN COALESCE(v_peso, peso_atual) ELSE peso_atual END
             WHERE id = v_id;
            IF v_peso >= 5 THEN
                UPDATE pesagens SET peso = v_peso
                 WHERE animal_id = v_id AND deleted_at IS NULL AND observacao = 'Peso ao nascer' AND peso IS DISTINCT FROM v_peso;
                IF NOT EXISTS (SELECT 1 FROM pesagens WHERE animal_id = v_id AND deleted_at IS NULL AND data_pesagem = v_ev.data_evento) THEN
                    INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
                    SELECT p_tenant_id, fazenda_id, v_id, v_peso, v_ev.data_evento, 'Peso ao nascer' FROM animais WHERE id = v_id;
                END IF;
            END IF;
        ELSIF p_cadastrar THEN
            PERFORM public.reproducao_criar_cria(p_evento_id, p_tenant_id, v_c, p_touro);
        END IF;
    END LOOP;

    UPDATE eventos_reprodutivos e
       SET crias_vivas = v_vivas, crias_mortas = v_mortas,
           id_cria = COALESCE((SELECT string_agg(a.brinco, ', ' ORDER BY a.created_at, length(a.brinco), a.brinco) FROM animais a
                                WHERE a.parto_evento_id = e.id AND a.deleted_at IS NULL), e.id_cria),
           sexo_cria = CASE WHEN p_crias->0->>'sexo' ILIKE 'F%' THEN 'Fêmea' ELSE 'Macho' END,
           peso_nascimento = COALESCE(NULLIF(p_crias->0->>'peso_nascimento', '')::numeric, e.peso_nascimento),
           numero_fetos = CASE jsonb_array_length(p_crias) WHEN 1 THEN 'Simples' WHEN 2 THEN 'Gemelar' ELSE 'Múltiplo' END
     WHERE e.id = p_evento_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.recalcular_fase_reprodutiva(p_animal_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_u    RECORD;
    v_fase text;
    v_partos int;
    v_ult date;
    v_sit  text;
    v_cob  date;
    v_prot date;
    v_sexo text;
    v_status text;
    v_jovem  text;
    v_matriz text;
BEGIN
    SELECT id, tipo_evento, resultado, data_evento INTO v_u
      FROM eventos_reprodutivos
     WHERE animal_id = p_animal_id
       AND tenant_id = p_tenant_id
       AND deleted_at IS NULL
       AND COALESCE(status, 'completed') = 'completed'
       AND (
            (tipo_evento = 'Palpação' AND resultado IN ('Prenha', 'Vazia'))
            OR tipo_evento = 'Parto'
       )
     ORDER BY data_evento DESC, created_at DESC
     LIMIT 1;

    v_fase := CASE
        WHEN v_u.tipo_evento = 'Palpação' THEN v_u.resultado
        WHEN v_u.tipo_evento = 'Parto' AND v_u.resultado IN ('Aborto', 'Natimorto') THEN 'Vazia'
        WHEN v_u.tipo_evento = 'Parto' THEN 'Lactação'
    END;

    -- Desmama encerra a lactação, mas não mexe em quem já está prenha de novo (o toque é o último
    -- conclusivo e decide sozinho). No gemelar, só depois da última cria desmamada.
    IF v_fase = 'Lactação'
       AND EXISTS (SELECT 1 FROM eventos_reprodutivos d
                    WHERE d.animal_id = p_animal_id AND d.tenant_id = p_tenant_id AND d.deleted_at IS NULL
                      AND d.tipo_evento = 'Desmama' AND d.data_evento >= v_u.data_evento)
       AND NOT EXISTS (SELECT 1 FROM animais c
                        WHERE c.parto_evento_id = v_u.id AND c.tenant_id = p_tenant_id AND c.deleted_at IS NULL
                          AND c.data_desmama IS NULL AND upper(COALESCE(c.status, '')) IN ('ATIVO', 'QUARENTENA')) THEN
        v_fase := 'Vazia';
    END IF;

    -- PCT-32 (REP-08): conta os partos de cria nascida e promove a fêmea jovem a matriz (Novilha -> Vaca) no primeiro parto; sem partos, desfaz
    -- só a promoção que o sistema fez (categoria_antes_parto guarda a categoria original).
    SELECT count(*), max(data_evento) INTO v_partos, v_ult
      FROM eventos_reprodutivos
     WHERE animal_id = p_animal_id AND tenant_id = p_tenant_id AND deleted_at IS NULL
       AND COALESCE(status, 'completed') = 'completed'
       AND tipo_evento = 'Parto' AND COALESCE(resultado, '') NOT IN ('Aborto', 'Natimorto');
    SELECT public.fn_nome_da_categoria(especie_id, 'jovem_femea'), public.fn_nome_da_categoria(especie_id, 'matriz') INTO v_jovem, v_matriz
      FROM animais WHERE id = p_animal_id AND tenant_id = p_tenant_id;
    UPDATE animais SET numero_partos = v_partos, data_ultimo_parto = v_ult,
           categoria = CASE WHEN v_partos >= 1 AND lower(categoria) = lower(v_jovem) THEN v_matriz
                            WHEN v_partos = 0 AND categoria_antes_parto IS NOT NULL THEN categoria_antes_parto
                            ELSE categoria END,
           categoria_antes_parto = CASE WHEN v_partos >= 1 AND lower(categoria) = lower(v_jovem) THEN categoria
                                        WHEN v_partos = 0 THEN NULL
                                        ELSE categoria_antes_parto END
     WHERE id = p_animal_id AND tenant_id = p_tenant_id;

    IF v_fase IS NOT NULL THEN
        UPDATE animais SET fase_atual = v_fase
         WHERE id = p_animal_id AND tenant_id = p_tenant_id;
    ELSE
        UPDATE animais SET fase_atual = DEFAULT
         WHERE id = p_animal_id AND tenant_id = p_tenant_id
           AND fase_atual IN ('Prenha', 'Vazia', 'Lactação');
    END IF;

    -- PCT-32 (REP-08): situação reprodutiva (só fêmea). Prioridade: descartada > protocolo em andamento iniciado
    -- depois do último evento > último evento (cobertura sem toque = COBERTA; toque Prenha; parto = PARIDA; toque Vazia,
    -- aborto/natimorto ou lactação já desmamada = VAZIA) > sem nenhum evento = NAO_EXPOSTA.
    SELECT sexo, status INTO v_sexo, v_status FROM animais WHERE id = p_animal_id AND tenant_id = p_tenant_id;
    IF NOT FOUND THEN
        RETURN;
    END IF;
    IF upper(COALESCE(v_sexo, '')) NOT IN ('F', 'FEMEA', 'FÊMEA') THEN
        v_sit := NULL;
    ELSIF upper(COALESCE(v_status, '')) = 'DESCARTADO' THEN
        v_sit := 'DESCARTE';
    ELSE
        SELECT max(data_evento) INTO v_cob
          FROM eventos_reprodutivos
         WHERE animal_id = p_animal_id AND tenant_id = p_tenant_id AND deleted_at IS NULL
           AND COALESCE(status, 'completed') = 'completed' AND tipo_evento IN ('IATF', 'Monta');
        SELECT max(pr.data_inicio) INTO v_prot
          FROM protocolo_animais pa
          JOIN protocolos_reprodutivos pr ON pr.id = pa.protocolo_id
         WHERE pa.animal_id = p_animal_id AND pa.status = 'ativo'
           AND pr.tenant_id = p_tenant_id AND pr.status = 'ativo';

        IF v_prot IS NOT NULL
           AND v_prot > GREATEST(COALESCE(v_u.data_evento, v_prot - 1), COALESCE(v_cob, v_prot - 1)) THEN
            v_sit := 'EM_PROTOCOLO';
        ELSIF v_cob IS NOT NULL AND (v_u.id IS NULL OR v_cob > v_u.data_evento) THEN
            v_sit := 'COBERTA';
        ELSIF v_fase = 'Prenha' THEN
            v_sit := 'PRENHA';
        ELSIF v_fase = 'Lactação' THEN
            v_sit := 'PARIDA';
        ELSIF v_fase = 'Vazia' THEN
            v_sit := 'VAZIA';
        ELSE
            v_sit := 'NAO_EXPOSTA';
        END IF;
    END IF;
    UPDATE animais SET situacao_reprodutiva = v_sit
     WHERE id = p_animal_id AND tenant_id = p_tenant_id AND situacao_reprodutiva IS DISTINCT FROM v_sit;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_painel_executivo(p_tenant_id uuid, p_fazendas uuid[] DEFAULT NULL::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje    date := public.fn_hoje();
    v_minhas  uuid[] := auth_helpers.fazendas_do_usuario();
    v_todas   boolean;
    v_rebanho jsonb;
    v_serie   jsonb;
    v_lotes   jsonb;
    v_ecc     jsonb;
BEGIN
    IF auth.uid() IS NULL OR NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;

    IF NOT public.fn_pode_ler_modulo_ou_tela('bovinocultura') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501';
    END IF;

    -- Fazendas: a lista pedida tem de caber na do usuário; sem lista, valem todas as que ele acessa.
    IF v_minhas IS NOT NULL THEN
        p_fazendas := coalesce(p_fazendas, v_minhas);
        IF NOT (p_fazendas <@ v_minhas) THEN
            RAISE EXCEPTION 'FAZENDA_NAO_PERMITIDA: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
        END IF;
    END IF;
    v_todas := p_fazendas IS NULL;

    -- cabeças do mesmo jeito do cartão Rebanho (fn_no_rebanho); a expressão é a VACA_DE_CORTE de utils/valorRebanho.ts
    SELECT coalesce(jsonb_agg(to_jsonb(g)), '[]'::jsonb) INTO v_rebanho
      FROM (SELECT nullif(btrim(a.categoria), '') AS categoria,
                   coalesce(a.finalidade, '') ~* 'corte|engorda|descarte' AS corte,
                   count(*) AS cabecas,
                   count(*) FILTER (WHERE k.kg > 0) AS com_peso,
                   coalesce(sum(k.kg) FILTER (WHERE k.kg > 0), 0) AS peso_total
              FROM public.animais a
             CROSS JOIN LATERAL (SELECT coalesce(nullif(a.peso_atual, 0), a.peso_inicial, 0) AS kg) k
             WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND public.fn_no_rebanho(a.status)
               AND (v_todas OR a.fazenda_id = ANY (p_fazendas))
             GROUP BY 1, 2) g;

    WITH pes AS (
        SELECT p.id, p.animal_id, p.peso, p.data_pesagem AS dia, p.created_at, a.lote_id, a.sexo, a.categoria, a.especie_id
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
                               AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
           AND p.data_pesagem >= v_hoje - 150
           AND (v_todas OR p.fazenda_id = ANY (p_fazendas))
    ),
    ord AS (
        SELECT pes.*,
               pes.peso - lag(pes.peso) OVER w AS ganho,
               pes.dia - lag(pes.dia) OVER w AS dias,
               row_number() OVER (PARTITION BY pes.animal_id ORDER BY pes.dia DESC, pes.created_at DESC, pes.id DESC) AS ult
          FROM pes
        WINDOW w AS (PARTITION BY pes.animal_id ORDER BY pes.dia, pes.created_at, pes.id)
    ),
    validos AS (
        SELECT * FROM ord WHERE dias > 0 AND abs(ganho / dias::numeric) <= 5
    ),
    semanas AS (
        SELECT i, v_hoje - 7 * (11 - i) AS fim FROM generate_series(0, 11) i
    ),
    serie AS (
        SELECT s.i, s.fim,
               (SELECT round(sum(v.ganho) / sum(v.dias)::numeric, 3) FROM validos v WHERE v.dia BETWEEN s.fim - 6 AND s.fim) AS gmd,
               (SELECT count(DISTINCT v.animal_id) FROM validos v WHERE v.dia BETWEEN s.fim - 6 AND s.fim) AS animais,
               (SELECT avg(o.peso) FROM ord o WHERE o.peso > 0 AND o.dia BETWEEN s.fim - 6 AND s.fim) AS peso
          FROM semanas s
    ),
    ultimas AS (
        SELECT o.lote_id, count(*) AS pesados, sum(o.peso) AS soma_peso,
               count(*) FILTER (WHERE o.sexo = 'F') AS femeas,
               count(*) FILTER (WHERE EXISTS (SELECT 1 FROM public.especies_categorias ec
                                               WHERE ec.especie_id = o.especie_id AND ec.papel IN ('cria_macho', 'cria_femea', 'matriz', 'reprodutor')
                                                 AND o.categoria ~* ec.reconhece)) AS cria
          FROM ord o
         WHERE o.ult = 1 AND o.lote_id IS NOT NULL AND o.peso > 0 AND o.dia >= v_hoje - 90
         GROUP BY o.lote_id
    ),
    ganhos AS (
        SELECT v.lote_id, sum(v.ganho) AS ganho, sum(v.dias) AS dias
          FROM validos v
         WHERE v.dia > v_hoje - 30 AND v.dia <= v_hoje AND v.lote_id IS NOT NULL
         GROUP BY v.lote_id
    )
    SELECT (SELECT jsonb_agg(jsonb_build_object('fim', s.fim, 'gmd', s.gmd, 'peso', s.peso, 'animais', s.animais) ORDER BY s.i)
              FROM serie s),
           (SELECT coalesce(jsonb_agg(jsonb_build_object(
                      'lote_id', l.id, 'nome', l.nome, 'finalidade', l.finalidade, 'peso_alvo', l.peso_alvo,
                      'confinado', EXISTS (SELECT 1 FROM public.confinamento c
                                            WHERE c.lote_id = l.id AND c.tenant_id = p_tenant_id
                                              AND c.status = 'active' AND c.deleted_at IS NULL),
                      'pesados', u.pesados, 'soma_peso', u.soma_peso, 'femeas', u.femeas, 'cria', u.cria,
                      'ganho', coalesce(g.ganho, 0), 'dias_animal', coalesce(g.dias, 0))), '[]'::jsonb)
              FROM ultimas u
              JOIN public.lotes l ON l.id = u.lote_id AND l.tenant_id = p_tenant_id AND l.deleted_at IS NULL
              LEFT JOIN ganhos g ON g.lote_id = u.lote_id)
      INTO v_serie, v_lotes;

    SELECT jsonb_build_object('avaliados', count(*), 'baixo', count(*) FILTER (WHERE x.ecc < 3)) INTO v_ecc
      FROM (SELECT DISTINCT ON (e.animal_id) e.ecc
              FROM public.eventos_reprodutivos e
              JOIN public.animais a ON a.id = e.animal_id AND a.deleted_at IS NULL
                                   AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
             WHERE e.tenant_id = p_tenant_id AND e.deleted_at IS NULL AND e.ecc IS NOT NULL
               AND (v_todas OR e.fazenda_id = ANY (p_fazendas))
             ORDER BY e.animal_id, e.data_evento DESC, e.id) x
     WHERE x.ecc > 0;

    RETURN jsonb_build_object('rebanho', v_rebanho, 'serie', v_serie, 'lotes', v_lotes, 'ecc', v_ecc);
END
$function$;

CREATE OR REPLACE FUNCTION public.get_paddock_lotation_summary(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores de pastagem.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH pastos_ativos AS (
      SELECT p.id, p.area, p.status, p.capacidade_ua
      FROM public.pastos p
      WHERE p.tenant_id = v_auth_tenant
        AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
        AND p.deleted_at IS NULL
    ),
    animais_ativos AS (
      SELECT a.pasto_id,
             CASE WHEN COALESCE(a.peso_atual, 0) > 0 THEN a.peso_atual / 450.0
                  ELSE COALESCE(
                    (SELECT AVG(r.peso_atual) / 450.0 FROM public.animais r
                      WHERE r.tenant_id = v_auth_tenant AND r.deleted_at IS NULL AND COALESCE(r.peso_atual, 0) > 0
                        AND r.especie_id = a.especie_id AND r.categoria IS NOT DISTINCT FROM a.categoria),
                    public.fn_ua_sem_pesagem(a.especie_id, a.categoria)) END AS ua,
             (COALESCE(a.peso_atual, 0) <= 0) AS sem_peso
      FROM public.animais a
      WHERE a.tenant_id = v_auth_tenant
        AND a.deleted_at IS NULL
        AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
        AND a.pasto_id IN (SELECT id FROM pastos_ativos)
    )
    SELECT jsonb_build_object(
      'pastos_total',    (SELECT COUNT(*) FROM pastos_ativos),
      'area_total',      COALESCE((SELECT SUM(area) FROM pastos_ativos), 0),
      'ua_total',        COALESCE((SELECT SUM(ua) FROM animais_ativos), 0),
      'cabecas_total',   (SELECT COUNT(*) FROM animais_ativos),
      'animais_sem_peso', (SELECT COUNT(*) FROM animais_ativos WHERE sem_peso),
      'media_lotacao',   COALESCE((SELECT SUM(ua) FROM animais_ativos)
                                  / NULLIF((SELECT SUM(x.area) FROM pastos_ativos x WHERE x.area > 0 /*sem-descanso*/
                                      AND (COALESCE(x.status, '') NOT IN ('resting', 'em_reforma')
                                           OR EXISTS (SELECT 1 FROM animais_ativos z WHERE z.pasto_id = x.id))), 0), 0),
      'capacidade_total', COALESCE((SELECT SUM(x.area * COALESCE(NULLIF(x.capacidade_ua, 0), 1.0)) FROM pastos_ativos x
                                  WHERE COALESCE(x.status, '') NOT IN ('resting', 'em_reforma')
                                     OR EXISTS (SELECT 1 FROM animais_ativos z WHERE z.pasto_id = x.id)), 0),
      'pastos_descanso', (SELECT COUNT(*) FROM pastos_ativos WHERE status = 'resting'),
      'pastos_reforma',  (SELECT COUNT(*) FROM pastos_ativos WHERE status = 'em_reforma')
    ) INTO v_result;

    RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_sanitary_coverage(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_total INT := 0;
    v_vacinados INT := 0;
    v_ua NUMERIC := 0;
    v_custo_mes NUMERIC := 0;
    v_aplicacoes_mes INT := 0;
    v_mes DATE := date_trunc('month', public.fn_hoje_tenant())::date;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores de sanidade.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT COUNT(*),
           COALESCE(SUM(COALESCE(NULLIF(a.peso_atual, 0), sp.peso_sem_pesagem_kg) / 450.0), 0),
           COUNT(*) FILTER (WHERE EXISTS (
               SELECT 1 FROM sanidade s
               WHERE s.tenant_id = v_auth_tenant
                 AND s.deleted_at IS NULL
                 AND s.status = 'REALIZADO'
                 AND lower(COALESCE(s.tipo, '')) = 'vacina'
                 AND s.data_manejo >= public.fn_hoje_tenant() - INTERVAL '365 days'
                 AND (
                       s.animal_id = a.id
                    OR EXISTS (SELECT 1 FROM sanidade_animais sa
                               WHERE sa.sanidade_id = s.id AND sa.animal_id = a.id)
                    OR (s.animal_id IS NULL AND s.lote_id IS NOT NULL AND s.lote_id = a.lote_id
                        AND NOT EXISTS (SELECT 1 FROM sanidade_animais sa2 WHERE sa2.sanidade_id = s.id))
                 )
           ))
    INTO v_total, v_ua, v_vacinados
    FROM animais a
    JOIN especies sp ON sp.id = a.especie_id
    WHERE a.tenant_id = v_auth_tenant
      AND a.deleted_at IS NULL
      AND a.status IN ('ATIVO', 'QUARENTENA')
      AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id);

    SELECT COUNT(*) INTO v_aplicacoes_mes
    FROM sanidade s
    WHERE s.tenant_id = v_auth_tenant
      AND s.deleted_at IS NULL
      AND s.status = 'REALIZADO'
      AND s.data_manejo >= v_mes
      AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id);

    SELECT COALESCE(SUM(sa.valor_total_aplicado), 0) INTO v_custo_mes
    FROM sanidade_animais sa
    JOIN sanidade s ON s.id = sa.sanidade_id AND s.deleted_at IS NULL AND s.status = 'REALIZADO'
    WHERE sa.tenant_id = v_auth_tenant
      AND sa.data_aplicacao >= v_mes
      AND (p_fazenda_id IS NULL OR sa.fazenda_id = p_fazenda_id);

    RETURN jsonb_build_object(
        'cobertura',      CASE WHEN v_total > 0 THEN round(100.0 * v_vacinados / v_total, 1) ELSE 0 END,
        'aplicacoes_mes', v_aplicacoes_mes,
        'custo_ua',       CASE WHEN v_ua > 0 THEN round(v_custo_mes / v_ua, 2) ELSE 0 END,
        'animais_total',  v_total,
        'animais_vacinados', v_vacinados
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.indicadores_historico(p_area text, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_t     uuid := auth_helpers.get_tenant_efetivo();
    v_hoje  date := public.fn_hoje_tenant();
    v_mes0  date;
    v_uni   uuid;
    v_pode  boolean;
    r       jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL THEN
        RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
    END IF;
    v_pode := CASE
        WHEN p_area IN ('rebanho', 'lotes', 'pastos', 'sanidade', 'confinamento') THEN public.fn_pode_ler_modulo_ou_tela('bovinocultura')
        WHEN p_area = 'reproducao' THEN public.fn_pode_modulo('bovinocultura_reproducao', 'read')
        WHEN p_area = 'nutricao'   THEN public.fn_pode_modulo('bovinocultura_nutricao', 'read')
        WHEN p_area IN ('caixa', 'titulos') THEN public.fn_pode_modulo('financeiro', 'read')
    END;
    IF v_pode IS NULL THEN
        RAISE EXCEPTION 'Área de indicadores desconhecida.' USING ERRCODE = '22023';
    ELSIF NOT v_pode THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver estes indicadores.' USING ERRCODE = '42501';
    END IF;
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_fazenda_id IS NOT NULL THEN
        SELECT f.unidade_id INTO v_uni FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = v_t;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Fazenda não encontrada nesta organização.' USING ERRCODE = '42501';
        END IF;
    END IF;
    v_mes0 := (date_trunc('month', v_hoje::timestamp) - interval '6 months')::date;

    IF p_area = 'rebanho' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7)),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        por_mes AS (SELECT d.mes, d.fim, count(*) AS cabecas, avg(d.peso) FILTER (WHERE d.ativo AND d.peso > 0) AS peso_medio,
                           sum(d.peso_pesagem) FILTER (WHERE d.ativo) AS peso_total, avg(d.peso_pesagem) FILTER (WHERE d.ativo) AS peso_medio_pesados,
                           array_agg(d.animal_id) FILTER (WHERE d.ativo) AS ids
                      FROM dia d GROUP BY d.mes, d.fim),
        pontos(indicador, mes, valor) AS (
            SELECT 'cabecas', m.mes, COALESCE(p.cabecas, 0)::numeric FROM meses m LEFT JOIN por_mes p USING (mes)
            UNION ALL SELECT 'peso_medio', p.mes, p.peso_medio FROM por_mes p
            UNION ALL SELECT 'peso_total', p.mes, p.peso_total FROM por_mes p
            UNION ALL SELECT 'peso_medio_pesados', p.mes, p.peso_medio_pesados FROM por_mes p
            UNION ALL SELECT 'gmd', p.mes, (SELECT sum(g.ganho_kg) / NULLIF(sum(g.dias), 0)::numeric
                                              FROM public.fn_gmd_animais(v_t, p.ids, p_data_ref => p.fim) g) FROM por_mes p
            UNION ALL SELECT 'saidas', m.mes, (SELECT count(*) FROM public.fn_rebanho_permanencia(v_t, p_fazenda_id) x
                                                WHERE x.saiu_do_rebanho AND x.fim BETWEEN m.mes AND m.fim) FROM meses m
            UNION ALL SELECT 'pesagens', m.mes, (SELECT count(*) FROM public.pesagens x JOIN public.animais a ON a.id = x.animal_id AND a.deleted_at IS NULL
                                                  WHERE x.tenant_id = v_t AND x.deleted_at IS NULL AND x.data_pesagem BETWEEN m.mes AND m.fim
                                                    AND (p_fazenda_id IS NULL OR x.fazenda_id = p_fazenda_id)) FROM meses m
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'lotes' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7) x WHERE x.ativo),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        lt AS (SELECT l.id, l.capacidade, upper(COALESCE(l.status, '')) IN ('ATIVO', 'ACTIVE') AS ativo,
                      LEAST(l.data_inicio, (l.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS desde
                 FROM public.lotes l
                WHERE l.tenant_id = v_t AND l.deleted_at IS NULL AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)),
        no_lote AS (SELECT d.mes, d.lote_id, count(*) AS n, stddev_samp(d.peso) FILTER (WHERE d.peso > 0) AS desvio,
                           avg(d.peso) FILTER (WHERE d.peso > 0) AS media, count(*) FILTER (WHERE d.peso > 0) AS pesados
                      FROM dia d JOIN lt ON lt.id = d.lote_id AND lt.ativo GROUP BY d.mes, d.lote_id),
        pontos(indicador, mes, valor) AS (
            SELECT 'lotes', m.mes, (SELECT count(*) FROM lt WHERE lt.desde <= m.fim)::numeric FROM meses m
            UNION ALL SELECT 'animais', m.mes, COALESCE((SELECT sum(n.n) FROM no_lote n WHERE n.mes = m.mes), 0) FROM meses m
            UNION ALL SELECT 'ocupacao', m.mes,
                   100.0 * COALESCE((SELECT sum(n.n) FROM no_lote n JOIN lt ON lt.id = n.lote_id AND lt.capacidade > 0 AND lt.desde <= m.fim WHERE n.mes = m.mes), 0)
                   / NULLIF((SELECT sum(lt.capacidade) FROM lt WHERE lt.ativo AND lt.capacidade > 0 AND lt.desde <= m.fim), 0) FROM meses m
            UNION ALL SELECT 'uniformidade', n.mes, avg(100.0 * n.desvio / n.media) FROM no_lote n WHERE n.pesados >= 3 AND n.media > 0 GROUP BY n.mes
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'pastos' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7)),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        pt AS (SELECT p.id, p.area, p.area * COALESCE(NULLIF(p.capacidade_ua, 0), 1.0) AS capacidade,
                      COALESCE(p.status, '') IN ('resting', 'em_reforma') AS parado, (p.created_at AT TIME ZONE 'America/Sao_Paulo')::date AS desde
                 FROM public.pastos p
                WHERE p.tenant_id = v_t AND p.deleted_at IS NULL AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)),
        cat AS (SELECT a.especie_id, a.categoria, avg(a.peso_atual) / 450.0 AS ua FROM public.animais a
                 WHERE a.tenant_id = v_t AND a.deleted_at IS NULL AND a.peso_atual > 0 GROUP BY a.especie_id, a.categoria),
        no_pasto AS (SELECT d.mes, d.pasto_id,
                            sum(CASE WHEN d.peso > 0 THEN d.peso / 450.0
                                     ELSE COALESCE(c.ua, public.fn_ua_sem_pesagem(a.especie_id, a.categoria)) END) AS ua
                       FROM dia d JOIN pt ON pt.id = d.pasto_id AND d.ativo JOIN public.animais a ON a.id = d.animal_id
                       LEFT JOIN cat c ON c.especie_id = a.especie_id AND c.categoria IS NOT DISTINCT FROM a.categoria
                      GROUP BY d.mes, d.pasto_id),
        uso AS (SELECT m.mes, sum(pt.area) AS area_total,
                       sum(pt.area) FILTER (WHERE pt.area > 0 AND (NOT pt.parado OR n.ua IS NOT NULL)) AS area_em_uso,
                       sum(pt.capacidade) FILTER (WHERE NOT pt.parado OR n.ua IS NOT NULL) AS capacidade, sum(n.ua) AS ua
                  FROM meses m JOIN pt ON pt.desde <= m.fim LEFT JOIN no_pasto n ON n.mes = m.mes AND n.pasto_id = pt.id
                 GROUP BY m.mes),
        pontos(indicador, mes, valor) AS (
            SELECT 'area', u.mes, u.area_total FROM uso u
            UNION ALL SELECT 'lotacao', u.mes, COALESCE(u.ua, 0) / NULLIF(u.area_em_uso, 0) FROM uso u
            UNION ALL SELECT 'capacidade', u.mes, u.capacidade FROM uso u
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'sanidade' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7) x WHERE x.ativo),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        s AS (SELECT x.id, x.animal_id, x.lote_id, x.data_manejo, lower(COALESCE(x.tipo, '')) = 'vacina' AS vacina, x.fazenda_id,
                     GREATEST(COALESCE(x.carencia_dias, 0), COALESCE(x.carencia_abate_dias, 0)) AS carencia
                FROM public.sanidade x
               WHERE x.tenant_id = v_t AND x.deleted_at IS NULL AND x.status = 'REALIZADO' AND x.data_manejo IS NOT NULL),
        alvo AS (
            SELECT s.data_manejo, s.vacina, s.carencia, s.animal_id, NULL::uuid AS lote_id FROM s WHERE s.animal_id IS NOT NULL
            UNION ALL
            SELECT s.data_manejo, s.vacina, s.carencia, sa.animal_id, NULL FROM s JOIN public.sanidade_animais sa ON sa.sanidade_id = s.id
            UNION ALL
            SELECT s.data_manejo, s.vacina, s.carencia, NULL, s.lote_id FROM s
             WHERE s.animal_id IS NULL AND s.lote_id IS NOT NULL
               AND NOT EXISTS (SELECT 1 FROM public.sanidade_animais sa2 WHERE sa2.sanidade_id = s.id)),
        marcas AS (
            SELECT d.mes, d.animal_id, bool_or(al.vacina AND al.data_manejo >= d.fim - 365) AS vacinado,
                   bool_or(al.carencia > 0 AND al.data_manejo + al.carencia >= d.fim) AS em_carencia
              FROM dia d JOIN alvo al ON al.data_manejo <= d.fim AND (al.animal_id = d.animal_id OR al.lote_id = d.lote_id)
             GROUP BY d.mes, d.animal_id),
        -- animal nunca pesado conta o peso presumido da espécie, como no cartão
        reb AS (SELECT d.mes, count(*) AS n,
                       sum(COALESCE(NULLIF(CASE WHEN d.fim = v_hoje THEN a.peso_atual ELSE d.peso_pesagem END, 0), sp.peso_sem_pesagem_kg) / 450.0) AS ua
                  FROM dia d JOIN public.animais a ON a.id = d.animal_id JOIN public.especies sp ON sp.id = a.especie_id GROUP BY d.mes),
        pontos(indicador, mes, valor) AS (
            SELECT 'cobertura', b.mes, 100.0 * (SELECT count(*) FROM marcas k WHERE k.mes = b.mes AND k.vacinado) / b.n FROM reb b
            UNION ALL SELECT 'carencia', b.mes, (SELECT count(*) FROM marcas k WHERE k.mes = b.mes AND k.em_carencia)::numeric FROM reb b
            UNION ALL SELECT 'aplicacoes', m.mes, (SELECT count(*) FROM s WHERE s.data_manejo BETWEEN m.mes AND m.fim
                                                    AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id))::numeric FROM meses m
            UNION ALL SELECT 'custo_ua', m.mes,
                   COALESCE((SELECT sum(sa.valor_total_aplicado) FROM public.sanidade_animais sa JOIN s ON s.id = sa.sanidade_id
                              WHERE sa.data_aplicacao BETWEEN m.mes AND m.fim AND (p_fazenda_id IS NULL OR sa.fazenda_id = p_fazenda_id)), 0)
                   / NULLIF(b.ua, 0) FROM meses m JOIN reb b USING (mes)
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'confinamento' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7) x WHERE x.ativo),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        c AS (SELECT x.* FROM public.confinamento x
               WHERE x.tenant_id = v_t AND x.deleted_at IS NULL AND x.data_inicio IS NOT NULL AND (p_fazenda_id IS NULL OR x.fazenda_id = p_fazenda_id)
                 AND (COALESCE(x.status, '') <> 'archived' OR x.data_fim IS NOT NULL)),
        curral AS (SELECT m.mes, m.fim, c.id, c.lote_id, c.data_inicio,
                          COALESCE(NULLIF((SELECT count(*) FROM dia d WHERE d.mes = m.mes AND d.lote_id = c.lote_id), 0),
                                   c.cabecas_entrada, c.capacidade_animais, 0) AS cabecas
                     FROM meses m JOIN c ON c.data_inicio <= m.fim AND (COALESCE(c.status, '') <> 'archived' OR c.data_fim > m.fim)),
        ids AS (SELECT d.mes, d.fim, array_agg(DISTINCT d.animal_id) AS ids FROM dia d JOIN curral k ON k.mes = d.mes AND k.lote_id = d.lote_id GROUP BY d.mes, d.fim),
        trato AS (SELECT k.mes, k.cabecas, k.fim - GREATEST(k.mes, k.data_inicio) + 1 AS dias,
                         (SELECT sum(n.valor_total_consumido) FROM public.nutricao_animais n
                           WHERE n.tenant_id = v_t AND n.lote_id = k.lote_id AND n.data_consumo BETWEEN GREATEST(k.mes, k.data_inicio) AND k.fim) AS custo
                    FROM curral k),
        pontos(indicador, mes, valor) AS (
            SELECT 'animais', m.mes, COALESCE((SELECT sum(k.cabecas) FROM curral k WHERE k.mes = m.mes), 0)::numeric FROM meses m
            UNION ALL SELECT 'currais', m.mes, (SELECT count(*) FROM curral k WHERE k.mes = m.mes)::numeric FROM meses m
            UNION ALL SELECT 'gmd', i.mes, (SELECT sum(g.ganho_kg) / NULLIF(sum(g.dias), 0)::numeric FROM public.fn_gmd_animais(v_t, i.ids, p_data_ref => i.fim) g) FROM ids i
            UNION ALL SELECT 'diaria', t.mes, sum(t.custo) / NULLIF(sum(t.cabecas * t.dias), 0) FROM trato t WHERE t.custo > 0 AND t.cabecas > 0 GROUP BY t.mes
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'reproducao' THEN
        WITH meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                         FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        reb AS MATERIALIZED (SELECT m.mes, x.animal_id FROM meses m
                              JOIN public.fn_rebanho_permanencia(v_t, p_fazenda_id) x ON x.ini <= m.fim AND (x.fim IS NULL OR x.fim > m.fim)),
        ev AS (SELECT e.*, CASE WHEN e.tipo_evento = 'Palpação' AND e.resultado = 'Prenha' THEN 'PRENHA'
                                WHEN e.tipo_evento = 'Palpação' AND e.resultado = 'Vazia' THEN 'VAZIA'
                                WHEN e.tipo_evento = 'Parto' AND e.resultado = 'Aborto' THEN 'ABORTO'
                                WHEN e.tipo_evento = 'Parto' THEN 'PARTO' END AS tipo
                 FROM public.eventos_reprodutivos e
                WHERE e.tenant_id = v_t AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
                  AND e.animal_id IS NOT NULL AND e.data_evento IS NOT NULL
                  AND (p_fazenda_id IS NULL OR e.fazenda_id = p_fazenda_id)),
        ultimo AS (SELECT DISTINCT ON (m.mes, e.animal_id) m.mes, m.fim, e.*
                     FROM meses m JOIN ev e ON e.tipo IS NOT NULL AND e.data_evento <= m.fim
                     JOIN reb ON reb.mes = m.mes AND reb.animal_id = e.animal_id
                    ORDER BY m.mes, e.animal_id, e.data_evento DESC, e.created_at DESC, e.id DESC),
        prenhas AS (SELECT u.mes, u.fim,
                           COALESCE(u.data_cobertura,
                                    CASE WHEN COALESCE(u.dias_gestacao, 0) > 0 THEN u.data_evento - u.dias_gestacao END,
                                    (SELECT b.data_evento FROM ev b WHERE b.animal_id = u.animal_id AND b.tipo_evento IN ('IATF', 'Monta')
                                        AND b.data_evento BETWEEN u.data_evento - sp.cobertura_ate_parto_max_dias AND u.data_evento ORDER BY b.data_evento DESC LIMIT 1),
                                    u.data_evento) + public.fn_dias_gestacao(a.raca, v_t, a.especie_id)::int AS previsao
                      FROM ultimo u JOIN public.animais a ON a.id = u.animal_id JOIN public.especies sp ON sp.id = a.especie_id WHERE u.tipo = 'PRENHA'),
        exposta AS (SELECT m.mes, m.fim, e.animal_id, max(e.data_evento) AS cob
                      FROM meses m JOIN ev e ON e.tipo_evento IN ('IATF', 'Monta') AND e.data_evento BETWEEN m.fim - 365 AND m.fim - 30
                      JOIN reb ON reb.mes = m.mes AND reb.animal_id = e.animal_id
                     GROUP BY m.mes, m.fim, e.animal_id),
        partos AS (SELECT e.data_evento, e.data_evento - lag(e.data_evento) OVER (PARTITION BY e.animal_id ORDER BY e.data_evento, e.created_at) AS dias
                     FROM ev e WHERE e.tipo = 'PARTO'),
        pontos(indicador, mes, valor) AS (
            SELECT 'prenhez', x.mes, 100.0 * count(*) FILTER (WHERE EXISTS (SELECT 1 FROM ev b WHERE b.animal_id = x.animal_id AND b.tipo = 'PRENHA'
                                                                             AND b.data_evento BETWEEN x.cob AND x.fim)) / count(*)
              FROM exposta x GROUP BY x.mes
            UNION ALL SELECT 'prenhas', m.mes, (SELECT count(*) FROM prenhas p WHERE p.mes = m.mes)::numeric FROM meses m WHERE EXISTS (SELECT 1 FROM ev)
            UNION ALL SELECT 'partos_previstos', m.mes, (SELECT count(*) FROM prenhas p WHERE p.mes = m.mes AND p.previsao BETWEEN m.fim AND m.fim + 30)::numeric
              FROM meses m WHERE EXISTS (SELECT 1 FROM ev)
            UNION ALL SELECT 'intervalo', m.mes, (SELECT avg(p.dias) FROM partos p WHERE p.dias > 0 AND p.data_evento <= m.fim) FROM meses m
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'nutricao' THEN
        -- Mesmas travas de get_nutricao_indicadores: intervalo de 21 dias, trato em 80% dos dias, GMD até 3 kg
        WITH meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                         FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        linhas AS (
            SELECT n.animal_id, n.data_consumo AS dia, n.quantidade_kg AS kg, n.lote_id, n.valor_total_consumido AS valor,
                   n.quantidade_kg * COALESCE(NULLIF(d.percentual_ms, 0), 88) / 100.0
                     * CASE WHEN t.fornecido_kg > 0 THEN GREATEST(0, 1 - COALESCE(t.sobra_kg, 0) / t.fornecido_kg) ELSE 1 END AS ms,
                   COALESCE(d.tipo = 'Total Mix' OR (upper(n.fase) = 'CONFINAMENTO' AND d.tipo IS DISTINCT FROM 'Sal Mineral'), false) AS total
              FROM public.nutricao_animais n
              LEFT JOIN public.dietas d ON d.id = n.dieta_id
              LEFT JOIN public.tratos t ON t.id = n.trato_id
             WHERE n.tenant_id = v_t AND (p_fazenda_id IS NULL OR n.fazenda_id = p_fazenda_id)
               AND n.data_consumo > v_mes0 - 90 AND n.data_consumo <= v_hoje),
        por_dia AS (SELECT animal_id, dia, sum(ms) AS ms FROM linhas WHERE total AND animal_id IS NOT NULL AND kg > 0 GROUP BY 1, 2),
        pesos AS (SELECT m.mes, p.animal_id, min(p.data_pesagem) AS ini, max(p.data_pesagem) AS fim,
                         (array_agg(p.peso ORDER BY p.data_pesagem DESC, p.created_at DESC))[1] - (array_agg(p.peso ORDER BY p.data_pesagem, p.created_at))[1] AS ganho
                    FROM meses m JOIN public.pesagens p ON p.tenant_id = v_t AND p.deleted_at IS NULL AND p.peso > 0
                                                       AND p.data_pesagem > m.fim - 90 AND p.data_pesagem <= m.fim
                   WHERE p.animal_id IN (SELECT animal_id FROM por_dia) AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
                   GROUP BY m.mes, p.animal_id),
        pares AS (SELECT w.mes, w.ganho, w.fim - w.ini AS dias, c.ms, c.dias_trato
                    FROM pesos w CROSS JOIN LATERAL (SELECT sum(x.ms) AS ms, count(*) AS dias_trato FROM por_dia x
                                                      WHERE x.animal_id = w.animal_id AND x.dia >= w.ini AND x.dia < w.fim) c
                   WHERE w.fim - w.ini >= 21),
        sup AS (SELECT m.mes, l.animal_id, max(l.dia) - min(l.dia) AS dias,
                       sum(l.kg) - sum(l.kg) FILTER (WHERE l.dia = (SELECT max(y.dia) FROM linhas y WHERE y.animal_id = l.animal_id AND NOT y.total
                                                                       AND y.dia > m.fim - 90 AND y.dia <= m.fim)) AS kg
                  FROM meses m JOIN linhas l ON NOT l.total AND l.animal_id IS NOT NULL AND l.kg > 0 AND l.dia > m.fim - 90 AND l.dia <= m.fim
                 GROUP BY m.mes, l.animal_id),
        pontos(indicador, mes, valor) AS (
            SELECT 'diaria', m.mes, sum(l.valor) / NULLIF(count(DISTINCT (l.animal_id, l.dia)), 0)
              FROM meses m JOIN linhas l ON l.lote_id IS NOT NULL AND l.dia BETWEEN m.mes AND m.fim GROUP BY m.mes
            UNION ALL SELECT 'conversao', p.mes, CASE WHEN sum(p.ganho) > 0 THEN sum(p.ms) / sum(p.ganho) END
              FROM pares p WHERE p.dias_trato >= 0.8 * p.dias AND abs(p.ganho / p.dias) <= 3 GROUP BY p.mes
            UNION ALL SELECT 'consumo_ms', m.mes, sum(x.ms) / count(*) FROM meses m JOIN por_dia x ON x.dia BETWEEN m.mes AND m.fim GROUP BY m.mes
            UNION ALL SELECT 'suplemento', u.mes, 1000 * sum(u.kg) / NULLIF(sum(u.dias), 0) FROM sup u WHERE u.dias > 0 GROUP BY u.mes
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'titulos' THEN
        WITH meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                         FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        t AS (SELECT 'pagar' AS lado, c.valor_total AS valor, c.data_vencimento AS venc,
                     LEAST(c.data_emissao, (c.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS desde,
                     CASE WHEN c.status = 'PAGO' THEN COALESCE((c.data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) END AS quitado
                FROM public.contas_pagar c
               WHERE c.tenant_id = v_t AND c.status IN ('PENDENTE', 'PAGO') AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
              UNION ALL
              SELECT 'receber', c.valor_total, c.data_vencimento,
                     LEAST(c.data_emissao, (c.created_at AT TIME ZONE 'America/Sao_Paulo')::date),
                     CASE WHEN c.status = 'RECEBIDO' THEN COALESCE((c.data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) END
                FROM public.contas_receber c
               WHERE c.tenant_id = v_t AND c.status IN ('PENDENTE', 'RECEBIDO') AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)),
        aberto AS (SELECT t.lado, m.mes, sum(t.valor) AS total, sum(t.valor) FILTER (WHERE t.venc < m.fim) AS vencido,
                          sum(t.valor) FILTER (WHERE t.venc BETWEEN m.fim AND m.fim + 30) AS em_30
                     FROM meses m JOIN t ON t.desde <= m.fim AND (t.quitado IS NULL OR t.quitado > m.fim) GROUP BY t.lado, m.mes),
        baixas AS (SELECT lower(b.titulo_tipo) AS lado, date_trunc('month', b.data::timestamp)::date AS mes, sum(b.valor) AS valor
                     FROM public.fn_caixa_por_baixa(v_t, p_fazenda_id, v_mes0, v_hoje) b GROUP BY 1, 2),
        lados AS (SELECT DISTINCT lado FROM t),
        pontos(indicador, mes, valor) AS (
            SELECT l.lado || '_' || i.nome, m.mes,
                   COALESCE(CASE i.nome WHEN 'aberto' THEN a.total WHEN 'vencido' THEN a.vencido WHEN 'em_30' THEN a.em_30 ELSE b.valor END, 0)
              FROM lados l CROSS JOIN meses m CROSS JOIN (VALUES ('aberto'), ('vencido'), ('em_30'), ('baixado')) i(nome)
              LEFT JOIN aberto a ON a.lado = l.lado AND a.mes = m.mes
              LEFT JOIN baixas b ON b.lado = l.lado AND b.mes = m.mes
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 2)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSE -- caixa
        WITH meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                         FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        -- mesma regra de fazenda do saldo consolidado
        cb AS (SELECT c.* FROM public.contas_bancarias c
                WHERE c.tenant_id = v_t AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id OR COALESCE(c.is_global, false)
                                             OR (c.unidade_id IS NOT NULL AND c.unidade_id = v_uni)
                                             OR (c.fazenda_id IS NULL AND c.unidade_id IS NULL))),
        mv AS (SELECT x.conta_bancaria_id, x.data, CASE WHEN x.tipo = 'CREDITO' THEN x.valor ELSE -x.valor END AS v,
                      x.transferencia_id IS NULL AND COALESCE(x.origem, '') <> 'SALDO_INICIAL' AS fluxo,
                      CASE WHEN x.tipo = 'DEBITO' AND x.origem IS DISTINCT FROM 'ESTORNO' THEN x.valor
                           WHEN x.tipo = 'CREDITO' AND x.origem IS NOT DISTINCT FROM 'ESTORNO' THEN -x.valor ELSE 0 END AS saida
                 FROM public.movimentos_bancarios x JOIN cb ON cb.id = x.conta_bancaria_id
                WHERE x.tenant_id = v_t AND x.data >= v_mes0),
        -- título antigo já quitado, sem baixa nem movimento no extrato: entra pelo valor cheio, como no cartão
        legado AS (SELECT q.tipo, q.quitado, q.valor FROM (
                      SELECT 'RECEBER' AS tipo, c.id, COALESCE((c.data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) AS quitado,
                             COALESCE(c.valor_baixado, c.valor_total) AS valor
                        FROM public.contas_receber c WHERE c.tenant_id = v_t AND c.status = 'RECEBIDO' AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
                      UNION ALL
                      SELECT 'PAGAR', c.id, COALESCE((c.data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento),
                             COALESCE(c.valor_baixado, c.valor_total)
                        FROM public.contas_pagar c WHERE c.tenant_id = v_t AND c.status = 'PAGO' AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)) q
                    WHERE q.quitado BETWEEN v_mes0 AND v_hoje
                      AND NOT EXISTS (SELECT 1 FROM public.titulos_baixas z WHERE z.titulo_tipo = q.tipo AND z.titulo_id = q.id)
                      AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios z WHERE z.titulo_tipo = q.tipo AND z.titulo_id = q.id)),
        t AS (SELECT 'P' AS lado, c.valor_total AS valor, c.data_vencimento AS venc, LEAST(c.data_emissao, (c.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS desde,
                     CASE WHEN c.status = 'PAGO' THEN COALESCE((c.data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) END AS quitado
                FROM public.contas_pagar c WHERE c.tenant_id = v_t AND c.status IN ('PENDENTE', 'PAGO') AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
              UNION ALL
              SELECT 'R', c.valor_total, c.data_vencimento, LEAST(c.data_emissao, (c.created_at AT TIME ZONE 'America/Sao_Paulo')::date),
                     CASE WHEN c.status = 'RECEBIDO' THEN COALESCE((c.data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) END
                FROM public.contas_receber c WHERE c.tenant_id = v_t AND c.status IN ('PENDENTE', 'RECEBIDO') AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)),
        bx AS (SELECT b.titulo_tipo, b.data, b.valor FROM public.fn_caixa_por_baixa(v_t, p_fazenda_id, v_mes0 - 90, v_hoje) b),
        base AS (
            SELECT m.mes, m.fim,
                   (SELECT count(*) FROM cb WHERE (cb.created_at AT TIME ZONE 'America/Sao_Paulo')::date <= m.fim) AS contas,
                   (SELECT sum(cb.saldo_atual) FROM cb) - COALESCE((SELECT sum(mv.v) FROM mv WHERE mv.data > m.fim), 0) AS saldo,
                   COALESCE((SELECT sum(mv.v) FROM mv WHERE mv.fluxo AND mv.data BETWEEN m.mes AND m.fim), 0)
                     + COALESCE((SELECT sum(CASE WHEN g.tipo = 'RECEBER' THEN g.valor ELSE -g.valor END) FROM legado g WHERE g.quitado BETWEEN m.mes AND m.fim), 0) AS resultado,
                   COALESCE((SELECT sum(mv.saida) FROM mv WHERE mv.fluxo AND mv.data BETWEEN m.mes AND m.fim), 0)
                     + COALESCE((SELECT sum(g.valor) FROM legado g WHERE g.tipo = 'PAGAR' AND g.quitado BETWEEN m.mes AND m.fim), 0) AS saiu,
                   COALESCE((SELECT sum(bx.valor) FROM bx WHERE bx.titulo_tipo = 'PAGAR' AND bx.data BETWEEN m.fim - 90 AND m.fim), 0) AS pago_90,
                   COALESCE((SELECT sum(bx.valor) FROM bx WHERE bx.titulo_tipo = 'RECEBER' AND bx.data BETWEEN m.fim - 90 AND m.fim), 0) AS recebido_90,
                   COALESCE((SELECT sum(t.valor) FROM t WHERE t.lado = 'P' AND t.desde <= m.fim AND (t.quitado IS NULL OR t.quitado > m.fim)), 0) AS pagar,
                   COALESCE((SELECT sum(t.valor) FROM t WHERE t.lado = 'P' AND t.desde <= m.fim AND (t.quitado IS NULL OR t.quitado > m.fim) AND t.venc <= m.fim + 30), 0) AS pagar_30,
                   COALESCE((SELECT sum(t.valor) FROM t WHERE t.lado = 'R' AND t.desde <= m.fim AND (t.quitado IS NULL OR t.quitado > m.fim)), 0) AS receber
              FROM meses m),
        pontos(indicador, mes, valor) AS (
            SELECT 'saldo', b.mes, b.saldo FROM base b WHERE b.contas > 0
            UNION ALL SELECT 'resultado_mes', b.mes, b.resultado FROM base b
            UNION ALL SELECT 'folego', b.mes, GREATEST(0, b.saldo - b.pagar_30) / b.saiu FROM base b WHERE b.contas > 0 AND b.saiu > 0
            UNION ALL SELECT 'resultado_90', b.mes, b.recebido_90 - b.pago_90 FROM base b
            UNION ALL SELECT 'autonomia', b.mes, b.saldo / (b.pago_90 / 3) FROM base b WHERE b.contas > 0 AND b.pago_90 > 0
            UNION ALL SELECT 'folga', b.mes, (b.saldo + b.receber) / b.pagar FROM base b WHERE b.contas > 0 AND b.pagar > 0
            UNION ALL SELECT 'cpv', v.mes, v.cpv_total FROM public.vw_frota_cpv_vendidos v WHERE v.tenant_id = v_t AND v.mes BETWEEN v_mes0 AND v_hoje
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;
    END IF;

    RETURN COALESCE(r, '{}'::jsonb);
END
$function$;

CREATE OR REPLACE FUNCTION public.get_lot_weight_performance(p_tenant_id uuid, p_lote_id uuid DEFAULT NULL::uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_result json;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH meta AS (
        -- peso do boi gordo da fazenda (Configurações > Bovinocultura); padrão 520 kg
        SELECT COALESCE((SELECT CASE WHEN (f.configuracoes->'pecuaria'->>'pesoBoiGordo') ~ '^[0-9]+([.][0-9]+)?$'
                                     THEN (f.configuracoes->'pecuaria'->>'pesoBoiGordo')::numeric END
                           FROM public.fazendas f
                          WHERE f.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR f.id = p_fazenda_id)
                          ORDER BY f.created_at ASC, f.id ASC LIMIT 1), 520) AS p
    ),
    an AS (
        -- REB-34: o lote responde pelo animal que ESTAVA nele quando foi pesado (pesagens.lote_id),
        -- mesmo que hoje esteja em outro lote; QUARENTENA conta.
        SELECT a.id, a.brinco, a.nome, a.raca,
               -- meta de abate do animal: fêmea usa a proporção fêmea/macho da raça (mesma regra da tela)
               round(CASE WHEN a.especie_id = 'bovino' THEN (SELECT p FROM meta) ELSE sp.peso_terminado_kg END * CASE
                   WHEN upper(coalesce(a.sexo, '')) NOT IN ('F', 'FEMEA', 'FÊMEA') THEN 1
                   ELSE COALESCE(er.peso_terminado_femea_kg / er.peso_terminado_kg, sp.peso_terminado_femea_kg / sp.peso_terminado_kg)
               END) AS meta_abate
          FROM public.animais a
          JOIN public.especies sp ON sp.id = a.especie_id
          LEFT JOIN public.especies_racas er ON er.especie_id = a.especie_id
               AND translate(lower(er.raca), 'áàâãéêíóôõúç', 'aaaaeeiooouc') = translate(lower(btrim(a.raca)), 'áàâãéêíóôõúç', 'aaaaeeiooouc')
         WHERE a.tenant_id = p_tenant_id
           AND a.deleted_at IS NULL
           AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
           AND (p_lote_id IS NULL OR a.lote_id = p_lote_id
                OR EXISTS (SELECT 1 FROM public.pesagens pl
                            WHERE pl.animal_id = a.id AND pl.lote_id = p_lote_id AND pl.deleted_at IS NULL))
    ),
    ultima AS (
        SELECT DISTINCT ON (pe.animal_id) pe.animal_id, pe.peso
          FROM public.pesagens pe
          JOIN an ON an.id = pe.animal_id
         WHERE pe.tenant_id = p_tenant_id AND pe.deleted_at IS NULL
           AND (p_lote_id IS NULL OR pe.lote_id = p_lote_id)
         ORDER BY pe.animal_id, pe.data_pesagem DESC, pe.created_at DESC
    ),
    gmd AS (
        SELECT g.animal_id, g.ganho_kg, g.dias, g.data_ini, g.data_fim,
               g.ganho_kg / NULLIF(g.dias, 0)::numeric AS gmd
          FROM public.fn_gmd_animais(p_tenant_id, ARRAY(SELECT id FROM an)) g
    ),
    lote AS (
        SELECT an.id AS animal_id, an.brinco, an.nome, an.raca, an.meta_abate, u.peso, g.gmd
          FROM an
          JOIN ultima u ON u.animal_id = an.id
          LEFT JOIN gmd g ON g.animal_id = an.id
    ),
    stats AS (
        SELECT
            COUNT(*)                                        AS total_animais,
            COALESCE(AVG(peso), 0)                          AS avg_weight,
            MODE() WITHIN GROUP (ORDER BY raca)             AS dominant_breed,
            COUNT(*) FILTER (WHERE peso <  0.70 * meta_abate)                               AS count_light,
            COUNT(*) FILTER (WHERE peso >= 0.70 * meta_abate AND peso < 0.90 * meta_abate)   AS count_recria,
            COUNT(*) FILTER (WHERE peso >= 0.90 * meta_abate AND peso < meta_abate)          AS count_termination,
            COUNT(*) FILTER (WHERE peso >= meta_abate)                                       AS count_ready
        FROM lote
    ),
    gmd_grupo AS (
        SELECT COALESCE(ROUND(SUM(ganho_kg) / NULLIF(SUM(dias), 0)::numeric, 3), 0) AS avg_gmd,
               COUNT(*)      AS com_gmd,
               MIN(data_ini) AS d_ini,
               MAX(data_fim) AS d_fim
          FROM gmd
    ),
    qualidade AS (
        SELECT COUNT(*) FILTER (WHERE x.descartado)                                AS descartados,
               COUNT(*) FILTER (WHERE NOT x.descartado AND x.tipo_ini = 'ENTRADA') AS com_entrada
          FROM public.fn_gmd_pares(p_tenant_id, ARRAY(SELECT id FROM an)) x
    ),
    top5 AS (
        SELECT COALESCE(json_agg(t), '[]'::json) AS arr
        FROM (
            SELECT animal_id, brinco, raca, nome, gmd, peso
            FROM lote
            WHERE gmd IS NOT NULL
            ORDER BY gmd DESC
            LIMIT 5
        ) t
    )
    SELECT json_build_object(
        'avgWeight',     s.avg_weight,
        'avgGmd',        gg.avg_gmd,
        'gmdAnimais',    gg.com_gmd,
        'gmdDescartados', q.descartados,
        'gmdComEntrada', q.com_entrada,
        'gmdDataIni',    gg.d_ini,
        'gmdDataFim',    gg.d_fim,
        'totalCount',    s.total_animais,
        'dominantBreed', s.dominant_breed,
        'topPerformers', top5.arr,
        'classes', json_build_object(
            'light',       s.count_light,
            'recria',      s.count_recria,
            'termination', s.count_termination,
            'ready',       s.count_ready
        )
    )
    INTO v_result
    FROM stats s, gmd_grupo gg, top5, qualidade q;

    RETURN v_result;
END;
$function$;

create or replace view public.vw_pasto_ocupacao with (security_invoker = true) as
 WITH hoje AS (
         SELECT (now() AT TIME ZONE 'America/Sao_Paulo'::text)::date AS d
        ), atuais AS (
         SELECT a.pasto_id,
            a.tenant_id,
            a.lote_id,
                CASE
                    WHEN COALESCE(a.peso_atual, 0::numeric) > 0::numeric THEN a.peso_atual / 450.0
                    ELSE sp.peso_sem_pesagem_kg / 450.0
                END AS ua,
            COALESCE(( SELECT max(m.data_entrada) AS max
                   FROM pasto_movimentacoes m
                  WHERE m.tenant_id = a.tenant_id AND m.animal_id = a.id AND m.pasto_destino_id = a.pasto_id), (a.created_at AT TIME ZONE 'America/Sao_Paulo'::text)::date) AS entrou_em
           FROM animais a
             JOIN especies sp ON sp.id = a.especie_id
          WHERE a.pasto_id IS NOT NULL AND a.deleted_at IS NULL AND (upper(a.status) = ANY (ARRAY['ATIVO'::text, 'QUARENTENA'::text]))
        ), ocup AS (
         SELECT atuais.pasto_id,
            count(*)::integer AS cabecas,
            sum(atuais.ua) AS ua,
            min(atuais.entrou_em) AS ocupado_desde,
            count(DISTINCT atuais.lote_id) FILTER (WHERE atuais.lote_id IS NOT NULL)::integer AS lotes
           FROM atuais
          GROUP BY atuais.pasto_id
        ), saidas AS (
         SELECT m.pasto_origem_id AS pasto_id,
            max(m.data_saida) AS ultima_saida
           FROM pasto_movimentacoes m
          WHERE m.pasto_origem_id IS NOT NULL
          GROUP BY m.pasto_origem_id
        )
 SELECT p.id AS pasto_id,
    p.tenant_id,
    p.fazenda_id,
    p.nome,
    p.modulo,
    p.area,
    p.status,
    p.capacidade_ua,
    COALESCE(o.cabecas, 0) AS cabecas,
    COALESCE(o.ua, 0::numeric) AS ua,
        CASE
            WHEN p.area > 0::numeric THEN COALESCE(o.ua, 0::numeric) / p.area
            ELSE NULL::numeric
        END AS ua_ha,
    COALESCE(o.lotes, 0) AS lotes,
    o.ocupado_desde,
        CASE
            WHEN o.pasto_id IS NULL THEN s.ultima_saida
            ELSE NULL::date
        END AS vazio_desde,
        CASE
            WHEN o.pasto_id IS NOT NULL THEN (( SELECT hoje.d
               FROM hoje)) - o.ocupado_desde
            ELSE NULL::integer
        END AS dias_ocupado,
        CASE
            WHEN o.pasto_id IS NULL AND s.ultima_saida IS NOT NULL THEN (( SELECT hoje.d
               FROM hoje)) - s.ultima_saida
            ELSE NULL::integer
        END AS dias_descanso,
    p.dias_ocupacao_alvo,
    p.dias_descanso_alvo,
    p.altura_entrada_cm,
    p.altura_saida_cm,
    h.altura_cm AS ultima_altura_cm,
    h.data_manejo AS ultima_altura_em,
    h.momento AS ultima_altura_momento
   FROM pastos p
     LEFT JOIN ocup o ON o.pasto_id = p.id
     LEFT JOIN saidas s ON s.pasto_id = p.id
     LEFT JOIN LATERAL ( SELECT m.altura_cm,
            m.data_manejo,
            m.momento
           FROM pasto_manejos m
          WHERE m.pasto_id = p.id AND m.tipo = 'MEDICAO_ALTURA'::text AND m.deleted_at IS NULL
          ORDER BY m.data_manejo DESC, m.created_at DESC
         LIMIT 1) h ON true
  WHERE p.deleted_at IS NULL;

create or replace view public.vw_pasto_custo_animal with (security_invoker = true) as
 WITH gasto AS (
         SELECT m.tenant_id,
            m.pasto_id,
            m.id AS origem_id,
            'pasto_manejos'::text AS origem,
            m.data_manejo AS data,
            m.custo_total AS custo,
            fn_pecuaria_parametro(m.tenant_id, 'diasDiferimentoPasto'::text, 30::numeric, 1095::numeric, 365::numeric, m.fazenda_id)::integer AS dias
           FROM pasto_manejos m
          WHERE m.deleted_at IS NULL AND m.estornado_em IS NULL AND COALESCE(m.custo_total, 0::numeric) > 0::numeric
        UNION ALL
         SELECT e.tenant_id,
            r.pasto_id,
            e.id,
            'reforma_etapas'::text AS text,
            e.data_registro,
                CASE
                    WHEN (EXISTS ( SELECT 1
                       FROM categorias_sistema k
                      WHERE k.tenant_id = e.tenant_id AND k.is_custeio_rateio AND lower(btrim(k.nome)) = 'reforma de pastagem'::text)) THEN COALESCE(( SELECT sum(((i.value ->> 'quantidade'::text)::numeric) * COALESCE(NULLIF(i.value ->> 'valor_unitario'::text, ''::text)::numeric, 0::numeric)) AS sum
                       FROM jsonb_array_elements(COALESCE(e.itens_consumidos, '[]'::jsonb)) i(value)
                      WHERE NULLIF(i.value ->> 'quantidade'::text, ''::text) IS NOT NULL), 0::numeric) + COALESCE(e.horas_trabalhadas, 0::numeric) * COALESCE(e.custo_hora, 0::numeric)
                    ELSE e.custo_etapa
                END AS custo_etapa,
            (fn_pecuaria_parametro(e.tenant_id, 'anosVidaReformaPasto'::text, 1::numeric, 20::numeric, 5::numeric, r.fazenda_id) * 365::numeric)::integer AS int4
           FROM reforma_etapas e
             JOIN reformas_pasto r ON r.id = e.reforma_id AND r.tenant_id = e.tenant_id
          WHERE COALESCE(e.custo_etapa, 0::numeric) > 0::numeric
        ), janela AS (
         SELECT g.tenant_id,
            g.pasto_id,
            g.origem_id,
            g.origem,
            g.data,
            g.custo,
            g.dias,
            LEAST((now() AT TIME ZONE 'America/Sao_Paulo'::text)::date, g.data + g.dias - 1) AS ate
           FROM gasto g
          WHERE g.data <= (now() AT TIME ZONE 'America/Sao_Paulo'::text)::date
        ), parte AS (
         SELECT j.tenant_id,
            j.origem_id,
            j.origem,
            es.animal_id,
            j.custo * (j.ate - j.data + 1)::numeric / j.dias::numeric AS custo_decorrido,
            min(GREATEST(es.ini, j.data)) AS data,
            sum(LEAST(es.fim, j.ate) - GREATEST(es.ini, j.data) + 1)::numeric * (COALESCE(NULLIF(max(a.peso_atual), 0::numeric), NULLIF(max(a.peso_inicial), 0::numeric), max(sp.peso_sem_pesagem_kg)) / 450.0) AS ua_dias
           FROM janela j
             JOIN vw_pasto_estadias es ON es.pasto_id = j.pasto_id AND es.tenant_id = j.tenant_id AND es.ini <= j.ate AND es.fim >= j.data
             JOIN animais a ON a.id = es.animal_id
             JOIN especies sp ON sp.id = a.especie_id
          GROUP BY j.tenant_id, j.origem_id, j.origem, es.animal_id, j.custo, j.ate, j.data, j.dias
        )
 SELECT tenant_id,
    animal_id,
    origem,
    origem_id,
    data,
    custo_decorrido * ua_dias / NULLIF(sum(ua_dias) OVER (PARTITION BY origem, origem_id), 0::numeric) AS custo_rateado
   FROM parte p;

create or replace view public.vw_custo_despesa_animal with (security_invoker = true) as
 WITH g AS (
         SELECT d.tenant_id,
            d.mes,
            d.categoria_id,
            d.lote_id,
            d.fazenda_id,
            d.valor
           FROM vw_despesas_rateadas_mes d
        ), alvo AS (
         SELECT DISTINCT g_1.tenant_id,
            g_1.mes,
            g_1.lote_id,
            g_1.fazenda_id,
            (g_1.mes + '1 mon'::interval - '1 day'::interval)::date AS mes_fim
           FROM g g_1
        ), par AS MATERIALIZED (
         SELECT t.tenant_id,
            fn_pecuaria_parametro(t.tenant_id, 'diasDesmama'::text, 90::numeric, 365::numeric, 205::numeric)::integer AS desmama,
            fn_pecuaria_parametro(t.tenant_id, 'rateioDespesasUA'::text, 0::numeric, 1::numeric, 0::numeric) >= 1::numeric AS por_ua
           FROM ( SELECT DISTINCT g_1.tenant_id
                   FROM g g_1) t
        ), bicho AS MATERIALIZED (
         SELECT a.id,
            a.tenant_id,
            a.fazenda_id,
            (a.created_at AT TIME ZONE 'America/Sao_Paulo'::text)::date AS ini,
            COALESCE(a.baixa_data,
                CASE
                    WHEN upper(COALESCE(a.status, ''::text)) = ANY (ARRAY['VENDIDO'::text, 'ABATIDO'::text, 'MORTO'::text, 'DESCARTADO'::text, 'EXTRAVIADO'::text]) THEN (a.created_at AT TIME ZONE 'America/Sao_Paulo'::text)::date
                    ELSE timezone('America/Sao_Paulo'::text, now())::date
                END) AS fim,
                CASE
                    WHEN (lower(COALESCE(a.origem, ''::character varying)::text) = ANY (ARRAY['nascido'::text, 'nascimento'::text, 'nascimento na fazenda'::text])) AND (a.data_desmama IS NOT NULL OR a.data_nascimento IS NOT NULL) THEN COALESCE(a.data_desmama, a.data_nascimento + par.desmama)
                    ELSE NULL::date
                END AS desde,
                CASE
                    WHEN par.por_ua THEN COALESCE(NULLIF(a.peso_atual, 0::numeric), NULLIF(a.peso_inicial, 0::numeric), sp.peso_sem_pesagem_kg) / 450.0
                    ELSE 1::numeric
                END AS ua
           FROM par
             JOIN animais a ON a.tenant_id = par.tenant_id AND a.deleted_at IS NULL AND a.status IS DISTINCT FROM 'A_CHEGAR'::text
             JOIN especies sp ON sp.id = a.especie_id
        ), pres AS (
         SELECT x.tenant_id,
            x.mes,
            x.lote_id,
            x.fazenda_id,
            x.mes_fim,
            b.id AS animal_id,
            b.desde,
            b.ua,
            es.ini,
            es.fim
           FROM alvo x
             JOIN vw_frota_estadias_lote es ON es.tenant_id = x.tenant_id AND es.lote_id = x.lote_id AND es.ini <= x.mes_fim AND es.fim >= x.mes
             JOIN bicho b ON b.id = es.animal_id
          WHERE x.lote_id IS NOT NULL
        UNION ALL
         SELECT x.tenant_id,
            x.mes,
            x.lote_id,
            x.fazenda_id,
            x.mes_fim,
            b.id,
            b.desde,
            b.ua,
            b.ini,
            b.fim
           FROM alvo x
             JOIN bicho b ON b.tenant_id = x.tenant_id AND (x.fazenda_id IS NULL OR b.fazenda_id = x.fazenda_id) AND b.ini <= x.mes_fim AND b.fim >= x.mes
          WHERE x.lote_id IS NULL
        ), dias AS (
         SELECT p.tenant_id,
            p.mes,
            p.lote_id,
            p.fazenda_id,
            p.animal_id,
            sum(LEAST(p.fim, p.mes_fim) - GREATEST(p.ini, p.mes, p.desde) + 1)::numeric * max(p.ua) AS peso,
            max(LEAST(p.fim, p.mes_fim)) AS ate
           FROM pres p
          WHERE LEAST(p.fim, p.mes_fim) >= GREATEST(p.ini, p.mes, p.desde)
          GROUP BY p.tenant_id, p.mes, p.lote_id, p.fazenda_id, p.animal_id
        ), parte AS (
         SELECT d.tenant_id,
            d.mes,
            d.lote_id,
            d.fazenda_id,
            d.animal_id,
            d.peso,
            d.ate,
            d.peso / sum(d.peso) OVER (PARTITION BY d.tenant_id, d.mes, d.lote_id, d.fazenda_id) AS fracao
           FROM dias d
        )
 SELECT q.tenant_id,
    q.animal_id,
    g.lote_id AS lote_destino_id,
    g.fazenda_id AS fazenda_destino_id,
    g.mes,
    g.categoria_id,
    q.ate AS data,
    g.valor * q.fracao AS valor
   FROM parte q
     JOIN g ON g.tenant_id = q.tenant_id AND g.mes = q.mes AND NOT g.lote_id IS DISTINCT FROM q.lote_id AND NOT g.fazenda_id IS DISTINCT FROM q.fazenda_id;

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
            WHEN COALESCE(a.peso_atual, a.peso_inicial, 0::numeric) >= COALESCE(f.peso_meta_abate, 500::numeric) THEN (now() AT TIME ZONE 'America/Sao_Paulo'::text)::date
            WHEN (g.ganho_kg / NULLIF(g.dias, 0)::numeric) > 0::numeric THEN (now() AT TIME ZONE 'America/Sao_Paulo'::text)::date + ((COALESCE(f.peso_meta_abate, 500::numeric) - COALESCE(a.peso_atual, a.peso_inicial, 0::numeric)) / (g.ganho_kg / NULLIF(g.dias, 0)::numeric))::integer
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
    a.foto_url,
    a.especie_id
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

drop function public.fn_categoria_animal(text, date, boolean, integer, text, numeric, numeric, numeric, date);
drop function public.fn_categoria_calculavel(text);

revoke all on function public.fn_nome_da_categoria(text, text), public.fn_ua_sem_pesagem(text, text), public.fn_categoria_calculavel(text, text),
  public.fn_categoria_animal(text, text, date, boolean, integer, text, numeric, numeric, numeric, date) from public, anon;
grant execute on function public.fn_nome_da_categoria(text, text), public.fn_ua_sem_pesagem(text, text), public.fn_categoria_calculavel(text, text),
  public.fn_categoria_animal(text, text, date, boolean, integer, text, numeric, numeric, numeric, date) to authenticated, service_role;

notify pgrst, 'reload schema';
