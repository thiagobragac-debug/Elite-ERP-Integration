-- Etapa 1, parte 3 das criações: gestação, parto, toque, peso ao nascer e desmama seguem a espécie do animal.
-- Os números dos bovinos são os que já estavam escritos nas funções: nada muda para quem usa.

do $guarda$
declare
  r record;
begin
  for r in select * from (values
    ('public.fn_cobertura_da_gestacao(uuid,uuid,date,integer,date)', 'f302c5fefa393a3567976fb680603fea'),
    ('public.fn_pai_da_gestacao(uuid,uuid,date,text)', '63a9aa7225fc32851185d0297be0569d'),
    ('public.fn_matrizes_inaptas_cobertura(uuid,uuid[],date,text[])', 'cda820d4f45d7d6b0a5b2ca51bfd4c7b'),
    ('public.reproducao_criar_cria(uuid,uuid,jsonb,text)', 'b1f4146614d431d16b64a21cbd4666a1'),
    ('public.reproducao_registrar_crias(uuid,uuid,jsonb,boolean,text)', '2e15f76bd3cd31d993d71455be02a80f'),
    ('public.registrar_desmama(uuid,uuid,date,jsonb,uuid,boolean)', '118d484c372f933d6d7d252533c1fc4f'),
    ('public.reproducao_estacao_ciclos(uuid)', '10282cc0074fab305324343554e99dee'),
    ('public.estacao_monta_fatos(uuid)', '159024914351beee445bcbe01bc853a8'),
    ('public.animal_ficha_reprodutiva(uuid)', '1d6243157d962d2c87492bb5a356a459'),
    ('public.indicadores_historico(text,uuid)', '4318fae5d4d6a0aaf2fa261404ecdd5c'),
    ('public.register_reproduction_event(jsonb,uuid,text,jsonb,jsonb,uuid)', 'e87f7c25554610fcff8d956e6410ca0f'),
    ('public.executar_etapa_protocolo(uuid,uuid,uuid,date,text,uuid[],jsonb,jsonb,jsonb,boolean,jsonb)', 'b5069ff13bf97d75d515b9ac0b98845d'),
    ('public.reproducao_painel(uuid,text,boolean,integer,integer,uuid[],date)', '87e5a9849c8f83d50ad0f8d44375a088'),
    ('public.fn_dias_gestacao(text,uuid)', '29f6e235ed2f6f5a96cda76db8427c0c')
  ) x(funcao, esperado) loop
    if md5(pg_get_functiondef(r.funcao::regprocedure)) <> r.esperado then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.funcao;
    end if;
  end loop;
end
$guarda$;

-- 1) Os três números que faltavam na tabela de regras.
alter table public.especies
  add column parto_min_dias integer,
  add column toque_max_dias integer,
  add column peso_nascer_max_kg numeric;
update public.especies set parto_min_dias = 240, toque_max_dias = 300, peso_nascer_max_kg = 90 where id = 'bovino';
alter table public.especies
  alter column parto_min_dias set not null,
  alter column toque_max_dias set not null,
  alter column peso_nascer_max_kg set not null,
  add constraint especies_reproducao_valida check (
    parto_min_dias <= gestacao_min_dias and toque_max_dias <= gestacao_max_dias and peso_nascer_max_kg > 0);
comment on column public.especies.parto_min_dias is 'Parto antes disso, contado da cobertura, é aborto ou data errada.';
comment on column public.especies.toque_max_dias is 'Maior idade de gestação aceita no toque.';

-- 2) Gestação média por raça: estava copiada em duas funções. Igual a RACAS_GESTACAO nas telas.
create table public.especies_racas (
  especie_id text not null references public.especies (id),
  raca text not null,
  gestacao_dias integer not null check (gestacao_dias > 0),
  primary key (especie_id, raca)
);
comment on table public.especies_racas is 'Gestação média por raça. Igual a src/constants/livestock.ts (RACAS_GESTACAO); muda só por migration.';
insert into public.especies_racas (especie_id, raca, gestacao_dias) values
  ('bovino', 'Nelore', 290),
  ('bovino', 'Gir', 289),
  ('bovino', 'Guzerá', 289),
  ('bovino', 'Brahman', 292),
  ('bovino', 'Tabapuã', 289),
  ('bovino', 'Indubrasil', 290),
  ('bovino', 'Sindi', 288),
  ('bovino', 'Angus', 283),
  ('bovino', 'Hereford', 285),
  ('bovino', 'Charolês', 287),
  ('bovino', 'Limousin', 289),
  ('bovino', 'Simental', 287),
  ('bovino', 'Senepol', 285),
  ('bovino', 'Brangus', 287),
  ('bovino', 'Braford', 288),
  ('bovino', 'Santa Gertrudis', 289),
  ('bovino', 'Cruzado (corte)', 286),
  ('bovino', 'Girolando', 281),
  ('bovino', 'Holandês', 279),
  ('bovino', 'Jersey', 279),
  ('bovino', 'Pardo-Suíço', 284);
alter table public.especies_racas enable row level security;
revoke all on table public.especies_racas from public, anon, authenticated;
grant select on table public.especies_racas to authenticated, service_role;
create policy especies_racas_leitura on public.especies_racas for select to authenticated using (true);

-- 3) Regras da espécie de um animal, para as funções que tratam um animal por vez.
create function public.fn_regras_do_animal(p_animal uuid) returns public.especies
 language sql stable set search_path to 'public'
as $function$
  select sp.* from public.animais a join public.especies sp on sp.id = a.especie_id where a.id = p_animal
$function$;
revoke all on function public.fn_regras_do_animal(uuid) from public, anon;
grant execute on function public.fn_regras_do_animal(uuid) to authenticated, service_role;

-- 4) A espécie passa a ser obrigatória: quem esquecer de informar dá erro, em vez de contar gestação de vaca.
drop function public.fn_dias_gestacao(text, uuid);
create function public.fn_dias_gestacao(p_raca text, p_tenant uuid, p_especie text) returns integer
 language plpgsql stable set search_path to 'public'
as $function$
declare
  v_regra public.especies;
  v_alvo  text;
  v_cfg   jsonb;
  v_k     text;
  v_v     text;
  v_n     int;
  -- sem acento nem caixa (sem depender da extensão unaccent)
  sa constant text := 'áàâãäéèêëíìîïóòôõöúùûüçñ';
  sb constant text := 'aaaaaeeeeiiiiooooouuuucn';
begin
  select * into v_regra from especies where id = p_especie;
  if not found or p_raca is null or btrim(p_raca) = '' then
    return v_regra.gestacao_padrao_dias;
  end if;
  v_alvo := translate(lower(btrim(p_raca)), sa, sb);

  -- valor editado pela fazenda (a primeira da conta, como nas telas)
  select f.configuracoes->'pecuaria'->'gestacaoPorRaca' into v_cfg
    from fazendas f where f.tenant_id = p_tenant
   order by f.created_at asc, f.id asc limit 1;
  if v_cfg is not null and jsonb_typeof(v_cfg) = 'object' then
    for v_k, v_v in select key, value #>> '{}' from jsonb_each(v_cfg) loop
      if translate(lower(btrim(v_k)), sa, sb) = v_alvo and v_v ~ '^[0-9]+(\.[0-9]+)?$' then
        v_n := round(v_v::numeric)::int;
        if v_n between v_regra.gestacao_min_dias and v_regra.gestacao_max_dias then return v_n; end if;
      end if;
    end loop;
  end if;

  select r.gestacao_dias into v_n from especies_racas r
   where r.especie_id = p_especie and translate(lower(r.raca), sa, sb) = v_alvo;
  return coalesce(v_n, v_regra.gestacao_padrao_dias);
end;
$function$;
revoke all on function public.fn_dias_gestacao(text, uuid, text) from public, anon;
grant execute on function public.fn_dias_gestacao(text, uuid, text) to authenticated, service_role;

-- 5) Funções de reprodução: só trocam os números fixos pela regra da espécie.

CREATE OR REPLACE FUNCTION public.fn_cobertura_da_gestacao(p_tenant uuid, p_animal uuid, p_data_toque date, p_dias integer, p_data_cobertura date DEFAULT NULL::date)
 RETURNS TABLE(evento_id uuid, tipo_evento text, data_cobertura date, concepcao date, touro text, partida text, tecnico text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_concep date := CASE WHEN p_dias > 0 THEN p_data_toque - p_dias ELSE p_data_cobertura END;
    v_c      RECORD;
    v_max    int := (public.fn_regras_do_animal(p_animal)).cobertura_ate_parto_max_dias;
BEGIN
    SELECT e.id, e.tipo_evento AS tipo, e.data_evento AS dia, e.touro AS t, e.partida_semen AS p, e.tecnico AS k
      INTO v_c
      FROM eventos_reprodutivos e
     WHERE e.animal_id = p_animal AND e.tenant_id = p_tenant AND e.deleted_at IS NULL
       AND e.tipo_evento IN ('IATF', 'Monta') AND COALESCE(e.status, 'completed') = 'completed'
       AND e.data_evento <= p_data_toque
       AND CASE WHEN v_concep IS NOT NULL
                THEN abs(e.data_evento - v_concep) <= CASE WHEN e.tipo_evento = 'IATF' THEN 10 ELSE 15 END
                ELSE e.data_evento BETWEEN p_data_toque - v_max AND p_data_toque - 25 END
     ORDER BY CASE WHEN v_concep IS NOT NULL THEN abs(e.data_evento - v_concep) ELSE 0 END,
              e.data_evento DESC, (e.tipo_evento = 'IATF') DESC
     LIMIT 1;
    evento_id := v_c.id; tipo_evento := v_c.tipo; data_cobertura := v_c.dia;
    concepcao := COALESCE(v_concep, v_c.dia);
    touro := v_c.t; partida := v_c.p; tecnico := v_c.k;
    RETURN NEXT;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_pai_da_gestacao(p_tenant uuid, p_mae uuid, p_data_parto date, p_touro text DEFAULT NULL::text)
 RETURNS TABLE(touro text, raca text, cadastrado boolean, tipo_concepcao text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_mae    RECORD;
    v_antes  date;
    v_toque  RECORD;
    v_c      RECORD;
    v_t      RECORD;
    v_n      int;
    v_ident  text;
    v_id     uuid;
    v_sem    RECORD;
BEGIN
    SELECT a.raca, a.fazenda_id, a.especie_id, sp.cobertura_ate_parto_max_dias AS cobertura_max INTO v_mae
      FROM animais a JOIN especies sp ON sp.id = a.especie_id WHERE a.id = p_mae AND a.tenant_id = p_tenant;

    SELECT max(e.data_evento) INTO v_antes FROM eventos_reprodutivos e
     WHERE e.animal_id = p_mae AND e.tenant_id = p_tenant AND e.deleted_at IS NULL
       AND e.tipo_evento = 'Parto' AND COALESCE(e.status, 'completed') = 'completed' AND e.data_evento < p_data_parto;

    SELECT e.data_evento, e.dias_gestacao, e.data_cobertura INTO v_toque FROM eventos_reprodutivos e
     WHERE e.animal_id = p_mae AND e.tenant_id = p_tenant AND e.deleted_at IS NULL
       AND e.tipo_evento = 'Palpação' AND e.resultado = 'Prenha' AND COALESCE(e.status, 'completed') = 'completed'
       AND e.data_evento < p_data_parto AND e.data_evento > COALESCE(v_antes, p_data_parto - v_mae.cobertura_max)
     ORDER BY e.data_evento DESC, e.created_at DESC LIMIT 1;

    IF v_toque.data_evento IS NOT NULL THEN
        SELECT * INTO v_c FROM public.fn_cobertura_da_gestacao(
            p_tenant, p_mae, v_toque.data_evento, v_toque.dias_gestacao, v_toque.data_cobertura);
    ELSE
        -- Sem toque: conta a gestação da raça para trás a partir do parto.
        SELECT * INTO v_c FROM public.fn_cobertura_da_gestacao(
            p_tenant, p_mae, p_data_parto, public.fn_dias_gestacao(v_mae.raca, p_tenant, v_mae.especie_id), NULL);
    END IF;

    tipo_concepcao := CASE WHEN v_c.tipo_evento = 'IATF' THEN 'IATF' WHEN v_c.tipo_evento = 'Monta' THEN 'Monta Natural' END;
    v_ident := COALESCE(p_touro, NULLIF(btrim(COALESCE(v_c.touro, '')), ''));

    -- Touro a campo: se só um touro estava com ela na época da concepção, é o pai.
    IF v_ident IS NULL AND v_c.concepcao IS NOT NULL AND COALESCE(v_c.tipo_evento, 'Monta') = 'Monta' THEN
        SELECT count(DISTINCT COALESCE(t.animal_id::text, lower(t.identificacao))),
               (array_agg(t.animal_id))[1], min(t.identificacao)
          INTO v_n, v_id, v_ident
          FROM estacao_monta_touros t
          JOIN estacoes_monta e ON e.id = t.estacao_id AND e.deleted_at IS NULL
          JOIN estacao_monta_matrizes m ON m.estacao_id = e.id AND m.animal_id = p_mae
         WHERE t.tenant_id = p_tenant
           AND (t.lote_id IS NULL OR t.lote_id = m.lote_id_na_entrada)
           AND v_c.concepcao BETWEEN t.data_entrada - 10 AND COALESCE(t.data_saida, e.data_fim) + 10;
        IF v_n = 1 THEN
            tipo_concepcao := 'Monta Natural';
        ELSE
            v_ident := NULL; v_id := NULL;
        END IF;
    END IF;

    touro := v_ident; cadastrado := false;
    IF v_ident IS NOT NULL THEN
        SELECT a.brinco, a.raca INTO v_t
          FROM animais a
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL
           AND upper(left(COALESCE(a.sexo::text, ''), 1)) = 'M'
           AND (a.id = v_id OR (v_id IS NULL AND (lower(a.brinco) = lower(v_ident) OR lower(COALESCE(a.nome, '')) = lower(v_ident))))
         ORDER BY (a.fazenda_id IS NOT DISTINCT FROM v_mae.fazenda_id) DESC, (a.status = 'ATIVO') DESC, a.created_at DESC LIMIT 1;
        IF FOUND THEN
            touro := v_t.brinco; raca := v_t.raca; cadastrado := true;
        END IF;
    END IF;
    -- REP-12(c): sem touro cadastrado com raça, vale a raça do sêmen usado na cobertura que gerou a gestação
    -- (produtos.raca_semen). Touro cadastrado com raça continua mandando; sêmen sem raça informada segue "a confirmar".
    IF v_c.evento_id IS NOT NULL THEN
        SELECT p.nome AS nome, NULLIF(btrim(COALESCE(p.raca_semen, '')), '') AS raca INTO v_sem
          FROM eventos_reprodutivos e
          JOIN produtos p ON p.id = e.semen_produto_id AND p.tenant_id = p_tenant
         WHERE e.id = v_c.evento_id AND e.tenant_id = p_tenant;
        IF FOUND THEN
            IF touro IS NULL THEN
                touro := v_sem.nome;
            END IF;
            IF NULLIF(btrim(COALESCE(raca, '')), '') IS NULL AND v_sem.raca IS NOT NULL THEN
                raca := v_sem.raca;
            END IF;
        END IF;
    END IF;
    RETURN NEXT;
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
               pr.pos_parto, pr.idade_min, pr.peso_min, sp.cobertura_ate_parto_max_dias AS cobertura_max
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
        CASE WHEN v_sexo = 'F' THEN 'Bezerra' ELSE 'Bezerro' END, 'ATIVO', v_ev.data_evento,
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
                   categoria = CASE WHEN categoria IN ('Bezerro', 'Bezerra')
                                    THEN CASE WHEN v_sexo = 'F' THEN 'Bezerra' ELSE 'Bezerro' END ELSE categoria END,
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

CREATE OR REPLACE FUNCTION public.registrar_desmama(p_tenant_id uuid, p_fazenda_id uuid, p_data date, p_itens jsonb, p_lote_destino_id uuid DEFAULT NULL::uuid, p_forcar boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje      date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_item      jsonb;
    v_a         RECORD;
    v_lote      RECORD;
    v_peso      numeric;
    v_do_dia    numeric;
    v_nascer    numeric;
    v_estimado  boolean;
    v_idade     int;
    v_ajustado  numeric;
    v_mae       uuid;
    v_confirmar text[] := '{}';
    v_sem_mae   text[] := '{}';
    v_ids       uuid[] := '{}';
    v_r         jsonb;
    v_n         int := 0;
BEGIN
    IF auth.uid() IS NOT NULL THEN
        IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
            RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
        END IF;
        IF NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
            RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar a desmama.' USING ERRCODE = '42501';
        END IF;
        PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
    END IF;
    IF p_fazenda_id IS NULL THEN
        RAISE EXCEPTION 'Escolha a fazenda antes de lançar a desmama.';
    END IF;
    IF p_data IS NULL OR p_data > v_hoje THEN
        RAISE EXCEPTION 'Informe a data da desmama (hoje ou uma data passada).';
    END IF;
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um bezerro.';
    END IF;
    IF jsonb_array_length(p_itens) > 1000 THEN
        RAISE EXCEPTION 'Desmame no máximo 1.000 bezerros por lançamento.';
    END IF;

    FOR v_item IN SELECT DISTINCT ON (e->>'animal_id') e FROM jsonb_array_elements(p_itens) e ORDER BY e->>'animal_id' LOOP
        SELECT id, brinco, sexo, status, deleted_at, data_nascimento, mae_brinco, parto_evento_id,
               peso_inicial, fazenda_id, lote_id, data_desmama
          INTO v_a
          FROM animais WHERE id = NULLIF(v_item->>'animal_id', '')::uuid AND tenant_id = p_tenant_id FOR UPDATE;
        IF v_a.id IS NULL OR v_a.deleted_at IS NOT NULL OR upper(COALESCE(v_a.status, '')) NOT IN ('ATIVO', 'QUARENTENA') THEN
            RAISE EXCEPTION 'O animal % não está mais no rebanho. Atualize a lista.', COALESCE(v_a.brinco, '?');
        END IF;
        IF v_a.fazenda_id IS DISTINCT FROM p_fazenda_id THEN
            RAISE EXCEPTION 'O animal % está em outra fazenda.', v_a.brinco;
        END IF;
        IF v_a.data_nascimento IS NULL THEN
            RAISE EXCEPTION 'O animal % está sem data de nascimento. Informe no cadastro antes de desmamar.', v_a.brinco;
        END IF;
        v_idade := p_data - v_a.data_nascimento;
        IF v_idade < 0 THEN
            RAISE EXCEPTION 'A desmama do animal % não pode ser antes do nascimento (%).', v_a.brinco, to_char(v_a.data_nascimento, 'DD/MM/YYYY');
        ELSIF v_idade = 0 THEN
            RAISE EXCEPTION 'O animal % nasceu em % e não pode ser desmamado no mesmo dia do nascimento. Informe uma data posterior.', v_a.brinco, to_char(v_a.data_nascimento, 'DD/MM/YYYY');
        END IF;
        IF NOT p_forcar THEN
            IF v_a.data_desmama IS NOT NULL THEN
                v_confirmar := v_confirmar || (v_a.brinco || ': já desmamado em ' || to_char(v_a.data_desmama, 'DD/MM/YYYY'))::text;
            ELSIF v_idade NOT BETWEEN (public.fn_regras_do_animal(v_a.id)).desmama_min_dias AND (public.fn_regras_do_animal(v_a.id)).desmama_max_dias THEN
                v_confirmar := v_confirmar || (v_a.brinco || ': ' || v_idade || ' dias de idade')::text;
            END IF;
        END IF;

        v_peso := NULLIF(v_item->>'peso', '')::numeric;
        IF v_peso IS NOT NULL AND v_peso NOT BETWEEN 30 AND 500 THEN
            RAISE EXCEPTION 'Peso de desmama inválido para o animal % (30 a 500 kg).', v_a.brinco;
        END IF;
        v_do_dia := NULL;
        SELECT peso INTO v_do_dia FROM pesagens
         WHERE animal_id = v_a.id AND deleted_at IS NULL AND data_pesagem = p_data ORDER BY created_at DESC LIMIT 1;
        IF v_do_dia IS NULL AND v_peso IS NOT NULL THEN
            INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao, tipo)
            VALUES (p_tenant_id, v_a.fazenda_id, v_a.id, v_peso, p_data, 'Desmama', 'DESMAMA');
        ELSIF v_do_dia <> v_peso THEN
            -- Correção da própria desmama acerta a pesagem dela; pesagem feita à parte não é mexida.
            UPDATE pesagens SET peso = v_peso, tipo = 'DESMAMA'
             WHERE animal_id = v_a.id AND deleted_at IS NULL AND data_pesagem = p_data AND observacao = 'Desmama';
        END IF;
        v_peso := COALESCE(v_peso, v_do_dia);

        -- Peso ajustado aos 205 dias; sem peso ao nascer usa 30 kg e marca como estimado.
        v_nascer := CASE WHEN v_a.peso_inicial > 0 AND v_a.peso_inicial < 60 AND v_a.peso_inicial < v_peso THEN v_a.peso_inicial END;
        v_estimado := v_nascer IS NULL;
        v_nascer := COALESCE(v_nascer, 30);
        v_ajustado := CASE WHEN v_peso > v_nascer THEN round((v_peso - v_nascer) / v_idade * 205 + v_nascer, 2) END;

        UPDATE animais
           SET data_desmama = p_data, peso_desmama = v_peso, peso_ajustado_205 = v_ajustado,
               peso_ajustado_estimado = v_ajustado IS NOT NULL AND v_estimado, updated_at = now()
         WHERE id = v_a.id;

        -- Mãe: pelo parto que gerou a cria; sem ele, pelo brinco informado no cadastro.
        v_mae := NULL;
        IF v_a.parto_evento_id IS NOT NULL THEN
            SELECT animal_id INTO v_mae FROM eventos_reprodutivos WHERE id = v_a.parto_evento_id AND tenant_id = p_tenant_id;
        END IF;
        IF v_mae IS NULL AND NULLIF(btrim(COALESCE(v_a.mae_brinco, '')), '') IS NOT NULL THEN
            SELECT m.id INTO v_mae FROM animais m
             WHERE m.tenant_id = p_tenant_id AND m.brinco = v_a.mae_brinco AND m.deleted_at IS NULL
               AND upper(left(COALESCE(m.sexo::text, ''), 1)) = 'F' AND m.id <> v_a.id
             ORDER BY (m.fazenda_id IS NOT DISTINCT FROM v_a.fazenda_id) DESC, (m.status = 'ATIVO') DESC, m.created_at DESC LIMIT 1;
        END IF;
        IF v_mae IS NULL THEN
            v_sem_mae := v_sem_mae || v_a.brinco;
        ELSE
            UPDATE eventos_reprodutivos SET data_evento = p_data, peso_desmama = v_peso, id_cria = v_a.brinco
             WHERE cria_id = v_a.id AND tenant_id = p_tenant_id AND tipo_evento = 'Desmama' AND deleted_at IS NULL;
            IF NOT FOUND THEN
                INSERT INTO eventos_reprodutivos (
                    tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, id_cria, cria_id, sexo_cria, peso_desmama)
                SELECT p_tenant_id, COALESCE(m.fazenda_id, v_a.fazenda_id), m.id, 'Desmama', p_data, 'completed', v_a.brinco, v_a.id,
                       CASE WHEN upper(left(COALESCE(v_a.sexo::text, ''), 1)) = 'F' THEN 'Fêmea' ELSE 'Macho' END, v_peso
                  FROM animais m WHERE m.id = v_mae;
            END IF;
            PERFORM public.recalcular_fase_reprodutiva(v_mae, p_tenant_id);
        END IF;
        v_ids := v_ids || v_a.id;
        v_n := v_n + 1;
    END LOOP;

    -- Confere tudo antes de perguntar; o RAISE desfaz o que foi gravado acima.
    IF cardinality(v_confirmar) > 0 THEN
        RAISE EXCEPTION 'DESMAMA_CONFIRMAR: %', array_to_string(v_confirmar[1:15], '; ')
            || CASE WHEN cardinality(v_confirmar) > 15 THEN ' e mais ' || (cardinality(v_confirmar) - 15) ELSE '' END;
    END IF;

    -- Muda de lote pelas rotinas de movimentação (capacidade, sexo, permissão e histórico; outra fazenda só por romaneio).
    IF p_lote_destino_id IS NOT NULL THEN
        FOR v_lote IN SELECT lote_id, array_agg(id) AS ids FROM animais
                       WHERE id = ANY (v_ids) AND lote_id IS DISTINCT FROM p_lote_destino_id GROUP BY lote_id LOOP
            IF v_lote.lote_id IS NULL THEN
                v_r := public.assign_animals(v_lote.ids, p_lote_destino_id, p_data, 'Desmama', p_tenant_id, auth.uid());
            ELSE
                v_r := public.relocate_animals(v_lote.ids, v_lote.lote_id, p_lote_destino_id, p_data, 'Desmama', p_tenant_id, auth.uid());
            END IF;
            IF NOT COALESCE((v_r->>'success')::boolean, false) THEN
                RAISE EXCEPTION 'A desmama não foi gravada: %', COALESCE(v_r->>'error', 'não foi possível mover os bezerros de lote.');
            END IF;
            IF COALESCE((v_r->>'transferred')::int, (v_r->>'assigned')::int, 0) <> cardinality(v_lote.ids) THEN
                RAISE EXCEPTION 'A desmama não foi gravada: há bezerro em quarentena na seleção, que não pode mudar de lote agora.';
            END IF;
        END LOOP;
    END IF;

    RETURN jsonb_build_object('desmamados', v_n, 'sem_mae', to_jsonb(v_sem_mae));
END;
$function$;

CREATE OR REPLACE FUNCTION public.reproducao_estacao_ciclos(p_estacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_ini date; v_fim date; v_faz uuid;
  v_ciclos jsonb; v_paricao jsonb;
BEGIN
  IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'read') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a reprodução.' USING ERRCODE = '42501';
  END IF;
  SELECT e.data_inicio, e.data_fim, e.fazenda_id INTO v_ini, v_fim, v_faz
    FROM estacoes_monta e WHERE e.id = p_estacao_id AND e.tenant_id = v_tenant AND e.deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Estação não encontrada.'; END IF;
  IF v_faz IS NOT NULL AND NOT auth_helpers.pode_fazenda(v_faz) THEN
    RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
  END IF;

  WITH cob AS (
    SELECT e.animal_id, e.data_evento,
           lead(e.data_evento) OVER (PARTITION BY e.animal_id ORDER BY e.data_evento, e.created_at, e.id) AS prox
      FROM eventos_reprodutivos e
     WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
       AND e.tipo_evento IN ('IATF', 'Monta')
       AND (v_faz IS NULL OR e.fazenda_id = v_faz) AND auth_helpers.pode_fazenda(e.fazenda_id)
  ),
  dia AS (
    SELECT c.animal_id, c.data_evento, ((c.data_evento - v_ini) / 21) + 1 AS ciclo,
           (SELECT p.resultado FROM eventos_reprodutivos p
             WHERE p.animal_id = c.animal_id AND p.tenant_id = v_tenant AND p.deleted_at IS NULL
               AND (p.status = 'completed' OR p.status IS NULL) AND p.tipo_evento = 'Palpação' AND p.resultado IN ('Prenha', 'Vazia')
               AND p.data_evento >= c.data_evento AND (c.prox IS NULL OR p.data_evento < c.prox)
             ORDER BY p.data_evento, p.created_at LIMIT 1) AS diag
      FROM cob c
     WHERE c.data_evento BETWEEN v_ini AND v_fim
  ),
  g AS (
    SELECT ciclo,
           count(DISTINCT animal_id) AS expostas,
           count(DISTINCT animal_id) FILTER (WHERE diag = 'Prenha') AS prenhas,
           count(DISTINCT animal_id) FILTER (WHERE diag IS NULL) AS sem_diagnostico
      FROM dia GROUP BY ciclo
  )
  SELECT COALESCE(jsonb_agg(jsonb_build_object('ciclo', ciclo, 'inicio', v_ini + (ciclo - 1) * 21,
           'expostas', expostas, 'prenhas', prenhas, 'sem_diagnostico', sem_diagnostico) ORDER BY ciclo), '[]'::jsonb)
    INTO v_ciclos FROM g;

  -- parição das coberturas desta estação: dentro da faixa de gestação da espécie
  WITH expostas AS (
    SELECT e.animal_id, e.data_evento, e.data_parto_previsto,
           EXISTS (SELECT 1 FROM eventos_reprodutivos p
                    WHERE p.animal_id = e.animal_id AND p.tenant_id = v_tenant AND p.deleted_at IS NULL
                      AND p.tipo_evento = 'Palpação' AND p.resultado = 'Prenha' AND p.data_evento >= e.data_evento) AS prenha
      FROM eventos_reprodutivos e
     WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL AND e.tipo_evento IN ('IATF', 'Monta')
       AND e.data_evento BETWEEN v_ini AND v_fim
       AND (v_faz IS NULL OR e.fazenda_id = v_faz) AND auth_helpers.pode_fazenda(e.fazenda_id)
  ),
  ultima AS (
    SELECT DISTINCT ON (animal_id) * FROM expostas ORDER BY animal_id, data_evento DESC
  ),
  meses AS (
    SELECT to_char(COALESCE(u.data_parto_previsto, u.data_evento + public.fn_dias_gestacao(a.raca, v_tenant, a.especie_id)), 'YYYY-MM') AS mes, 1 AS previsto, 0 AS nascido
      FROM ultima u JOIN animais a ON a.id = u.animal_id WHERE u.prenha
    UNION ALL
    SELECT to_char(p.data_evento, 'YYYY-MM'), 0, 1
      FROM eventos_reprodutivos p
      JOIN animais an ON an.id = p.animal_id
      JOIN especies sp ON sp.id = an.especie_id
     WHERE p.tenant_id = v_tenant AND p.deleted_at IS NULL AND p.tipo_evento = 'Parto'
       AND COALESCE(p.resultado, '') NOT IN ('Aborto', 'Natimorto')
       AND EXISTS (SELECT 1 FROM expostas x WHERE x.animal_id = p.animal_id AND p.data_evento - x.data_evento BETWEEN sp.gestacao_min_dias AND sp.gestacao_max_dias)
  ),
  g AS (SELECT mes, sum(previsto) AS previstos, sum(nascido) AS nascidos FROM meses GROUP BY mes)
  SELECT COALESCE(jsonb_agg(jsonb_build_object('mes', mes, 'previstos', previstos, 'nascidos', nascidos) ORDER BY mes), '[]'::jsonb)
    INTO v_paricao FROM g;

  RETURN jsonb_build_object('ciclos', v_ciclos, 'paricao', v_paricao);
END
$function$;

CREATE OR REPLACE FUNCTION public.estacao_monta_fatos(p_estacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_est public.estacoes_monta%ROWTYPE;
    v_mat jsonb;
    v_tou jsonb;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT e.fazenda_id FROM public.estacoes_monta e WHERE e.id = p_estacao_id));

    v_est := public.fn_estacao_monta_autoriza(p_estacao_id, 'read');

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', m.id, 'animal_id', m.animal_id, 'brinco', a.brinco, 'raca', a.raca,
               'categoria', m.categoria_na_entrada, 'lote_id', m.lote_id_na_entrada, 'lote', l.nome,
               'data_entrada', m.data_entrada, 'data_saida', m.data_saida, 'motivo_saida', m.motivo_saida,
               'origem', m.origem,
               'status_animal', a.status, 'baixa_data', a.baixa_data,
               'partos_antes', h.partos, 'ultimo_parto_antes', h.ultimo,
               'data_nascimento', CASE WHEN a.data_nascimento_estimada THEN NULL ELSE a.data_nascimento END,
               'inseminacoes', COALESCE(i.lista, '[]'::jsonb),
               'ultima_cobertura', cob.ultima,
               'toque', t.resultado, 'toque_data', t.data_evento,
               'toque_prenha_data', pp.data_evento,
               'concepcao', g.concepcao,
               'prenhez_evento_id', g.evento_id, 'prenhez_tipo', g.tipo_evento,
               'prenhez_touro', g.touro, 'prenhez_partida', g.partida, 'prenhez_tecnico', g.tecnico,
               'parto_data', p.data_evento, 'parto_resultado', p.resultado,
               'crias_vivas', p.vivas, 'crias_mortas', p.mortas,
               'crias_desmamadas', COALESCE(c.desmamadas, 0), 'crias_mortas_ate_desmama', COALESCE(c.mortas, 0),
               'crias_ao_pe', COALESCE(c.ao_pe, 0), 'crias_desmamadas_com_peso', COALESCE(c.com_peso, 0),
               'kg_desmamado', COALESCE(c.kg, 0), 'kg_ajustado_205', COALESCE(c.kg205, 0)
           ) ORDER BY a.brinco), '[]'::jsonb)
      INTO v_mat
      FROM estacao_monta_matrizes m
      JOIN animais a ON a.id = m.animal_id
      JOIN especies sp ON sp.id = a.especie_id
      LEFT JOIN lotes l ON l.id = m.lote_id_na_entrada
      -- histórico antes de entrar: novilha, primípara ou multípara
      LEFT JOIN LATERAL (
          SELECT count(*) AS partos, max(x.data_evento) AS ultimo FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed' AND x.tipo_evento = 'Parto'
             AND COALESCE(x.resultado, '') <> 'Aborto' AND x.data_evento < m.data_entrada) h ON true
      -- coberturas na janela e a próxima depois do fim
      LEFT JOIN LATERAL (
          SELECT max(x.data_evento) FILTER (WHERE x.data_evento BETWEEN v_est.data_inicio AND v_est.data_fim) AS ultima,
                 min(x.data_evento) FILTER (WHERE x.data_evento > v_est.data_fim) AS proxima
            FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed' AND x.tipo_evento IN ('IATF', 'Monta')) cob ON true
      LEFT JOIN LATERAL (
          SELECT x.resultado, x.data_evento FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed'
             AND x.tipo_evento = 'Palpação' AND x.resultado IN ('Prenha', 'Vazia')
             AND x.data_evento > COALESCE(cob.ultima, m.data_entrada)
             AND x.data_evento <= LEAST(v_est.data_fim + 150, COALESCE(cob.proxima - 1, v_est.data_fim + 150))
           ORDER BY x.data_evento DESC, x.created_at DESC LIMIT 1) t ON true
      -- último toque positivo da estação (mesmo que depois tenha perdido a prenhez)
      LEFT JOIN LATERAL (
          SELECT x.data_evento, x.dias_gestacao, x.data_cobertura FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed'
             AND x.tipo_evento = 'Palpação' AND x.resultado = 'Prenha'
             AND x.data_evento > m.data_entrada
             AND x.data_evento <= LEAST(v_est.data_fim + 150, COALESCE(cob.proxima - 1, v_est.data_fim + 150))
           ORDER BY x.data_evento DESC, x.created_at DESC LIMIT 1) pp ON true
      LEFT JOIN LATERAL (
          SELECT x.id, x.data_evento, x.resultado,
                 COALESCE(x.crias_vivas, CASE WHEN x.resultado IN ('Aborto', 'Natimorto') THEN 0 ELSE 1 END) AS vivas,
                 COALESCE(x.crias_mortas, CASE WHEN x.resultado = 'Natimorto' THEN 1 ELSE 0 END) AS mortas
            FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed' AND x.tipo_evento = 'Parto'
             AND x.data_evento > CASE
                   WHEN pp.data_evento IS NOT NULL THEN pp.data_evento
                   WHEN x.resultado = 'Aborto' THEN COALESCE(cob.ultima, m.data_entrada)
                   ELSE v_est.data_inicio + sp.parto_min_dias END
             AND x.data_evento <= v_est.data_fim + sp.gestacao_max_dias - 10
             AND (cob.proxima IS NULL OR x.data_evento < cob.proxima)
           ORDER BY x.data_evento LIMIT 1) p ON true
      -- de qual cobertura é a gestação (toque positivo; sem toque, conta a gestação da raça a partir do parto)
      LEFT JOIN LATERAL public.fn_cobertura_da_gestacao(
          v_est.tenant_id, m.animal_id,
          COALESCE(pp.data_evento, p.data_evento),
          CASE WHEN pp.data_evento IS NOT NULL THEN pp.dias_gestacao
               WHEN p.resultado = 'Aborto' THEN NULL
               ELSE public.fn_dias_gestacao(a.raca, v_est.tenant_id, a.especie_id) END,
          pp.data_cobertura) g ON COALESCE(pp.data_evento, p.data_evento) IS NOT NULL
      LEFT JOIN LATERAL (
          SELECT jsonb_agg(jsonb_build_object(
                     'id', x.id, 'data', x.data_evento, 'touro', NULLIF(btrim(COALESCE(x.touro, '')), ''),
                     'partida', NULLIF(btrim(COALESCE(x.partida_semen, '')), ''),
                     'tecnico', NULLIF(btrim(COALESCE(x.tecnico, '')), '')) ORDER BY x.data_evento, x.created_at) AS lista
            FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed' AND x.tipo_evento = 'IATF'
             AND x.data_evento BETWEEN v_est.data_inicio AND v_est.data_fim) i ON true
      LEFT JOIN LATERAL (
          SELECT count(*) FILTER (WHERE k.data_desmama IS NOT NULL) AS desmamadas,
                 count(*) FILTER (WHERE k.data_desmama IS NOT NULL AND k.peso_desmama IS NOT NULL) AS com_peso,
                 count(*) FILTER (WHERE k.data_desmama IS NULL AND upper(COALESCE(k.status, '')) = 'MORTO') AS mortas,
                 count(*) FILTER (WHERE k.data_desmama IS NULL AND upper(COALESCE(k.status, '')) IN ('ATIVO', 'QUARENTENA')) AS ao_pe,
                 sum(k.peso_desmama) FILTER (WHERE k.data_desmama IS NOT NULL) AS kg,
                 sum(k.peso_ajustado_205) FILTER (WHERE k.data_desmama IS NOT NULL) AS kg205
            FROM animais k
           WHERE k.parto_evento_id = p.id AND k.tenant_id = v_est.tenant_id AND k.deleted_at IS NULL) c ON true
     WHERE m.estacao_id = v_est.id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', t.id, 'animal_id', t.animal_id, 'identificacao', t.identificacao,
               'lote_id', t.lote_id, 'lote', l.nome, 'data_entrada', t.data_entrada, 'data_saida', t.data_saida)
               ORDER BY l.nome NULLS FIRST, t.data_entrada, t.identificacao), '[]'::jsonb)
      INTO v_tou
      FROM estacao_monta_touros t LEFT JOIN lotes l ON l.id = t.lote_id
     WHERE t.estacao_id = v_est.id;

    RETURN jsonb_build_object('matrizes', v_mat, 'touros', v_tou);
END;
$function$;

CREATE OR REPLACE FUNCTION public.animal_ficha_reprodutiva(p_animal_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_an RECORD;
    v_hoje date := public.fn_hoje_tenant();
    v_res jsonb;
    v_ult_parto date; v_ult_palp_data date; v_ult_palp_res text; v_ult_cob date; v_conc_cob date;
    v_sit text := 'SEM_HISTORICO'; v_prev date; v_aberto int;
    v_partos int; v_iep_medio numeric; v_iep_ultimo int; v_crias jsonb; v_kg_desm numeric; v_n_desm int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a reprodução.' USING ERRCODE = '42501';
    END IF;
    SELECT id, brinco, raca, especie_id, sexo, fazenda_id, categoria, data_nascimento, deleted_at INTO v_an
      FROM animais WHERE id = p_animal_id AND tenant_id = v_tenant;
    IF NOT FOUND OR v_an.deleted_at IS NOT NULL THEN
        RAISE EXCEPTION 'Animal não encontrado.';
    END IF;
    IF v_an.fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(v_an.fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui a fazenda deste animal.' USING ERRCODE = '42501';
    END IF;

    IF upper(COALESCE(v_an.sexo, '')) IN ('M', 'MACHO') THEN
        WITH cob AS (
            SELECT e.id, e.animal_id, e.data_evento,
                   lead(e.data_evento) OVER (PARTITION BY e.animal_id ORDER BY e.data_evento, e.created_at, e.id) AS prox
              FROM eventos_reprodutivos e
             WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
               AND e.tipo_evento IN ('IATF', 'Monta')
        ),
        meus AS (
            SELECT c.*,
                   (SELECT p.resultado FROM eventos_reprodutivos p
                     WHERE p.animal_id = c.animal_id AND p.tenant_id = v_tenant AND p.deleted_at IS NULL
                       AND (p.status = 'completed' OR p.status IS NULL) AND p.tipo_evento = 'Palpação' AND p.resultado IN ('Prenha', 'Vazia')
                       AND p.data_evento >= c.data_evento AND (c.prox IS NULL OR p.data_evento < c.prox)
                     ORDER BY p.data_evento, p.created_at LIMIT 1) AS diag
              FROM cob c
             WHERE c.id IN (SELECT e.id FROM eventos_reprodutivos e
                             WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL
                               AND (e.touro_animal_id = p_animal_id OR (e.touro_animal_id IS NULL AND lower(btrim(e.touro)) = lower(v_an.brinco))))
        )
        SELECT jsonb_build_object(
                   'coberturas', count(*), 'prenhas', count(*) FILTER (WHERE diag = 'Prenha'),
                   'vazias', count(*) FILTER (WHERE diag = 'Vazia'), 'sem_diagnostico', count(*) FILTER (WHERE diag IS NULL),
                   'taxa_pct', CASE WHEN count(*) FILTER (WHERE diag IS NOT NULL) > 0
                                    THEN round(count(*) FILTER (WHERE diag = 'Prenha')::numeric / count(*) FILTER (WHERE diag IS NOT NULL) * 100, 1) END)
          INTO v_res FROM meus;
        SELECT COALESCE(jsonb_agg(jsonb_build_object('id', f.id, 'brinco', f.brinco, 'sexo', f.sexo,
                   'data_nascimento', f.data_nascimento, 'status', f.status) ORDER BY f.data_nascimento DESC NULLS LAST), '[]'::jsonb)
          INTO v_crias
          FROM animais f
         WHERE f.tenant_id = v_tenant AND f.deleted_at IS NULL AND (f.pai_id = p_animal_id OR (f.pai_id IS NULL AND lower(btrim(f.pai_brinco)) = lower(v_an.brinco)));
        RETURN jsonb_build_object('tipo', 'MACHO', 'brinco', v_an.brinco, 'monta', COALESCE(v_res, '{}'::jsonb), 'filhos', v_crias);
    END IF;

    -- Femea
    SELECT max(e.data_evento) INTO v_ult_parto FROM eventos_reprodutivos e
     WHERE e.animal_id = p_animal_id AND e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
       AND e.tipo_evento = 'Parto' AND COALESCE(e.resultado, '') <> 'Aborto';
    SELECT e.data_evento, e.resultado INTO v_ult_palp_data, v_ult_palp_res FROM eventos_reprodutivos e
     WHERE e.animal_id = p_animal_id AND e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
       AND e.tipo_evento = 'Palpação' AND e.resultado IN ('Prenha', 'Vazia')
     ORDER BY e.data_evento DESC, e.created_at DESC LIMIT 1;
    SELECT max(e.data_evento) INTO v_ult_cob FROM eventos_reprodutivos e
     WHERE e.animal_id = p_animal_id AND e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
       AND e.tipo_evento IN ('IATF', 'Monta');

    IF v_ult_palp_res = 'Prenha' AND v_ult_palp_data >= COALESCE(v_ult_parto, '0001-01-01'::date) THEN
        v_sit := 'PRENHA';
        SELECT max(e.data_evento) INTO v_conc_cob FROM eventos_reprodutivos e
         WHERE e.animal_id = p_animal_id AND e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
           AND e.tipo_evento IN ('IATF', 'Monta') AND e.data_evento <= v_ult_palp_data;
        v_prev := COALESCE((SELECT e.data_parto_previsto FROM eventos_reprodutivos e
                             WHERE e.animal_id = p_animal_id AND e.tenant_id = v_tenant AND e.deleted_at IS NULL AND e.data_parto_previsto IS NOT NULL
                               AND e.data_evento >= COALESCE(v_conc_cob, v_ult_palp_data)
                             ORDER BY e.data_evento DESC LIMIT 1),
                          v_conc_cob + public.fn_dias_gestacao(v_an.raca, v_tenant, v_an.especie_id));
    ELSIF v_ult_cob IS NOT NULL AND v_ult_cob >= COALESCE(v_ult_parto, '0001-01-01'::date)
          AND (v_ult_palp_data IS NULL OR v_ult_palp_data < v_ult_cob) THEN
        v_sit := 'COBERTA_SEM_DIAGNOSTICO';
    ELSIF v_ult_palp_res = 'Vazia' AND v_ult_palp_data >= COALESCE(v_ult_parto, '0001-01-01'::date) THEN
        v_sit := 'VAZIA';
    ELSIF v_ult_parto IS NOT NULL THEN
        v_sit := 'PARIDA';
    END IF;

    IF v_ult_parto IS NOT NULL THEN
        v_aberto := CASE WHEN v_sit = 'PRENHA' AND v_conc_cob IS NOT NULL THEN GREATEST(v_conc_cob - v_ult_parto, 0)
                         ELSE GREATEST(v_hoje - v_ult_parto, 0) END;
    END IF;

    WITH p AS (
        SELECT e.data_evento, lag(e.data_evento) OVER (ORDER BY e.data_evento) AS ant
          FROM (SELECT DISTINCT e0.data_evento FROM eventos_reprodutivos e0
                 WHERE e0.animal_id = p_animal_id AND e0.tenant_id = v_tenant AND e0.deleted_at IS NULL
                   AND (e0.status = 'completed' OR e0.status IS NULL) AND e0.tipo_evento = 'Parto' AND COALESCE(e0.resultado, '') <> 'Aborto') e
    )
    SELECT count(*), round(avg(data_evento - ant) FILTER (WHERE ant IS NOT NULL), 0),
           (SELECT (p2.data_evento - p2.ant) FROM p p2 WHERE p2.ant IS NOT NULL ORDER BY p2.data_evento DESC LIMIT 1)
      INTO v_partos, v_iep_medio, v_iep_ultimo FROM p;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', f.id, 'brinco', f.brinco, 'sexo', f.sexo, 'data_nascimento', f.data_nascimento,
               'peso_nascimento', COALESCE((SELECT e.peso_nascimento FROM eventos_reprodutivos e WHERE e.id = f.parto_evento_id), f.peso_inicial),
               'peso_desmama', COALESCE(f.peso_desmama, f.peso_desmama_kg), 'peso_ajustado_205', f.peso_ajustado_205, 'status', f.status)
               ORDER BY f.data_nascimento DESC NULLS LAST), '[]'::jsonb),
           COALESCE(sum(COALESCE(f.peso_desmama, f.peso_desmama_kg)), 0), count(COALESCE(f.peso_desmama, f.peso_desmama_kg))
      INTO v_crias, v_kg_desm, v_n_desm
      FROM animais f
     WHERE f.tenant_id = v_tenant AND f.deleted_at IS NULL
       AND (f.mae_id = p_animal_id OR (f.mae_id IS NULL AND lower(btrim(f.mae_brinco)) = lower(v_an.brinco)));

    RETURN jsonb_build_object(
        'tipo', 'FEMEA', 'brinco', v_an.brinco, 'situacao', v_sit, 'previsao_parto', v_prev,
        'partos', COALESCE(v_partos, 0), 'ultimo_parto', v_ult_parto, 'iep_medio_dias', v_iep_medio, 'iep_ultimo_dias', v_iep_ultimo,
        'dias_em_aberto', v_aberto, 'ultima_cobertura', v_ult_cob, 'crias', v_crias,
        'kg_desmamados', v_kg_desm, 'crias_desmamadas', v_n_desm);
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
        cat AS (SELECT a.categoria, avg(a.peso_atual) / 450.0 AS ua FROM public.animais a
                 WHERE a.tenant_id = v_t AND a.deleted_at IS NULL AND a.peso_atual > 0 GROUP BY a.categoria),
        no_pasto AS (SELECT d.mes, d.pasto_id,
                            sum(CASE WHEN d.peso > 0 THEN d.peso / 450.0
                                     ELSE COALESCE(c.ua, CASE WHEN a.categoria ILIKE 'bezerr%' THEN 0.3
                                                              WHEN a.categoria ILIKE 'garrote%' OR a.categoria ILIKE 'novilh%' THEN 0.6
                                                              WHEN a.categoria ILIKE 'touro%' THEN 1.25 ELSE 1.0 END) END) AS ua
                       FROM dia d JOIN pt ON pt.id = d.pasto_id AND d.ativo JOIN public.animais a ON a.id = d.animal_id
                       LEFT JOIN cat c ON c.categoria IS NOT DISTINCT FROM a.categoria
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
        -- animal nunca pesado conta 450 kg, como no cartão
        reb AS (SELECT d.mes, count(*) AS n,
                       sum(COALESCE(NULLIF(CASE WHEN d.fim = v_hoje THEN a.peso_atual ELSE d.peso_pesagem END, 0), 450) / 450.0) AS ua
                  FROM dia d JOIN public.animais a ON a.id = d.animal_id GROUP BY d.mes),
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

CREATE OR REPLACE FUNCTION public.register_reproduction_event(p_repro_payload jsonb, p_animal_id uuid, p_resultado text, p_produtos jsonb, p_insert_payload jsonb, p_event_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_event_id UUID := p_event_id;
    v_valida_regras BOOLEAN := (p_event_id IS NULL);   -- BOV-B-04: edição que muda data/resultado/tipo/gestação também é validada
    v_mudou BOOLEAN;
    v_total_custo_repro NUMERIC := 0;
    v_produto JSONB;
    v_sanidade_id UUID;
    v_produto_db RECORD;
    v_custo_unit NUMERIC;
    v_qtd NUMERIC;
    v_tem_produtos BOOLEAN;
    v_substituir BOOLEAN := COALESCE((p_repro_payload->>'substituir_produtos')::BOOLEAN, false);
    v_fazenda UUID := NULLIF(p_insert_payload->>'fazenda_id', '')::UUID;
    v_tipo TEXT := p_repro_payload->>'tipo_evento';
    v_data_evento DATE := (p_repro_payload->>'data_evento')::DATE;
    v_dias INT := NULLIF(p_repro_payload->>'dias_gestacao', '')::INT;
    v_cobertura DATE := NULLIF(p_repro_payload->>'data_cobertura', '')::DATE;
    v_responsavel TEXT;
    v_animal RECORD;
    v_regra public.especies;   -- regras da espécie da matriz
    v_carencia INT;
    v_deposito UUID;
    v_is_storable BOOLEAN;
    v_prod_nome TEXT;
    v_inapta TEXT;
    v_crias JSONB;
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_sa_id UUID;
    v_cm_data NUMERIC;
    v_tem_hist BOOLEAN;
    v_retro BOOLEAN;
    v_terceiros BOOLEAN;
    v_custo_final NUMERIC;
    v_total_final NUMERIC := 0;
    v_ult_parto DATE;
    v_forcar BOOLEAN := COALESCE(lower(p_repro_payload->>'forcar') IN ('true', 't', '1'), false);
    v_eh_semen BOOLEAN;
BEGIN
    -- PCT-03c: o tenant efetivo e o do payload quando informado (sessao de suporte), senao o do usuario; a guarda confere o acesso.
    v_auth_tenant := COALESCE((p_insert_payload->>'tenant_id')::UUID, auth_helpers.get_auth_tenant());
    p_produtos := COALESCE(p_produtos, '[]'::jsonb);
    v_tem_produtos := jsonb_array_length(p_produtos) > 0;
    v_responsavel := COALESCE(NULLIF(p_repro_payload->>'tecnico', ''), 'Sistema Automático');

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar eventos reprodutivos.';
    END IF;
    -- Gravações em `sanidade` feitas aqui já foram autorizadas pela permissão de Reprodução (SAN-03).
    PERFORM set_config('tauze.origem_reproducao', '1', true);

    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(v_auth_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT id, brinco, sexo, status, deleted_at, fazenda_id INTO v_animal
      FROM animais WHERE id = p_animal_id AND tenant_id = v_auth_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Acesso Negado: animal não pertence ao tenant da sessão.';
    END IF;
    v_regra := public.fn_regras_do_animal(p_animal_id);
    -- PCT-32 (REP-14): sem fazenda no payload (modo "todas as fazendas"), o evento fica na fazenda do animal;
    -- evento sem fazenda some da lista assim que uma fazenda é escolhida.
    IF v_fazenda IS NULL THEN
        v_fazenda := v_animal.fazenda_id;
    END IF;
    -- Evento reprodutivo é da matriz: fêmea, e viva (animal vendido/morto/excluído não recebe
    -- lançamento novo; a edição de um evento antigo continua permitida).
    IF upper(COALESCE(v_animal.sexo::text, '')) NOT IN ('F', 'FEMEA', 'FÊMEA') THEN
        RAISE EXCEPTION 'O animal % não é fêmea: eventos reprodutivos só podem ser lançados para matrizes.', COALESCE(v_animal.brinco, p_animal_id::text);
    END IF;
    IF p_event_id IS NULL AND (v_animal.deleted_at IS NOT NULL
                               OR upper(COALESCE(v_animal.status, '')) NOT IN ('ATIVO', 'QUARENTENA')) THEN
        RAISE EXCEPTION 'O animal % não está mais no rebanho (status: %); não é possível lançar novo evento.',
            COALESCE(v_animal.brinco, p_animal_id::text), COALESCE(v_animal.status, 'excluído');
    END IF;

    IF v_data_evento IS NULL THEN
        RAISE EXCEPTION 'A data do evento é obrigatória.';
    END IF;
    IF v_data_evento > public.fn_hoje_tenant() AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed' THEN
        RAISE EXCEPTION 'A data do evento (%) está no futuro. Confira a data ou lance como agendado.', to_char(v_data_evento, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;
    IF p_event_id IS NULL AND EXISTS (SELECT 1 FROM animais n WHERE n.id = p_animal_id AND n.data_nascimento > v_data_evento) THEN
        RAISE EXCEPTION 'A data do evento (%) é anterior ao nascimento da matriz %. Confira o brinco e a data.',
            to_char(v_data_evento, 'DD/MM/YYYY'), COALESCE(v_animal.brinco, p_animal_id::text) USING ERRCODE = 'P0001';
    END IF;
    -- Desmama tem rotina própria (peso, peso ajustado, lote da cria): evento solto não desmamaria ninguém.
    IF v_tipo = 'Desmama' OR EXISTS (
        SELECT 1 FROM eventos_reprodutivos e
         WHERE e.id = p_event_id AND e.tenant_id = v_auth_tenant AND e.tipo_evento = 'Desmama') THEN
        RAISE EXCEPTION 'A desmama é lançada e corrigida em "Desmamar lote", no bezerro, com data e peso.';
    END IF;

    -- Cobertura nova e concluída em matriz inapta. Antes só o formulário avisava (e só para
    -- prenhez); o lançamento em lote e qualquer outra tela passavam direto.
    --   Monta: recusa se o último diagnóstico é Prenha.
    --   IATF : também recusa recém-parida e novilha abaixo da idade/peso mínimos.
    -- BOV-B-04: editar só observação/técnico/custo continua livre; mas mudar data, tipo, resultado, dias de gestação ou
    -- status (parto e toque) reaplica as travas de parto e de toque, como num lançamento novo.
    IF p_event_id IS NOT NULL THEN
        SELECT (e.data_evento IS DISTINCT FROM v_data_evento
                OR e.tipo_evento IS DISTINCT FROM v_tipo
                OR COALESCE(e.resultado, '') IS DISTINCT FROM COALESCE(p_resultado, '')
                OR e.dias_gestacao IS DISTINCT FROM v_dias
                OR COALESCE(e.status, 'completed') IS DISTINCT FROM COALESCE(p_repro_payload->>'status', 'completed'))
          INTO v_mudou
          FROM eventos_reprodutivos e WHERE e.id = p_event_id AND e.tenant_id = v_auth_tenant;
        v_valida_regras := COALESCE(v_mudou, false);
    END IF;
    -- Editar um evento antigo continua livre para IATF/Monta (inaptidão) e para edições que não mudam os campos acima.
    IF p_event_id IS NULL
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND v_tipo IN ('IATF', 'Monta') THEN
        v_inapta := public.fn_matrizes_inaptas_mensagem(
            v_auth_tenant, ARRAY[p_animal_id], v_data_evento,
            CASE WHEN v_tipo = 'IATF'
                 THEN ARRAY['PRENHA', 'POS_PARTO', 'IDADE', 'PESO']
                 ELSE ARRAY['PRENHA'] END);
        IF v_inapta IS NOT NULL THEN
            RAISE EXCEPTION 'Não é possível lançar % para esta matriz. % Corrija o histórico reprodutivo (toque "Vazia", parto ou aborto) antes de uma nova cobertura.',
                CASE WHEN v_tipo = 'IATF' THEN 'a inseminação' ELSE 'a monta' END, v_inapta;
        END IF;
    END IF;

    -- PCT-32 (REP-16): coerência do parto no servidor (parto novo e concluído; aborto não conta como parto).
    --   1. intervalo menor que o mínimo da espécie desde o último parto; 2. parto antes do mínimo de dias da cobertura informada.
    -- Quem tem permissão de aprovação pode forçar ("forcar": true) depois de conferir o brinco.
    IF v_tipo = 'Parto' AND v_valida_regras
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND COALESCE(p_repro_payload->>'resultado', '') <> 'Aborto' THEN
        IF v_forcar AND auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'approve') THEN
            RAISE EXCEPTION 'Acesso Negado: lançar parto fora da regra exige permissão de aprovação em Reprodução.';
        END IF;
        IF NOT v_forcar THEN
            SELECT max(e.data_evento) INTO v_ult_parto FROM eventos_reprodutivos e
             WHERE e.tenant_id = v_auth_tenant AND e.animal_id = p_animal_id AND e.deleted_at IS NULL
               AND e.tipo_evento = 'Parto' AND COALESCE(e.status, 'completed') = 'completed'
               AND COALESCE(e.resultado, '') <> 'Aborto'
               AND (v_event_id IS NULL OR e.id <> v_event_id)
               AND e.data_evento > v_data_evento - v_regra.intervalo_entre_partos_min_dias AND e.data_evento < v_data_evento + v_regra.intervalo_entre_partos_min_dias
               AND e.data_evento <> v_data_evento;
            IF v_ult_parto IS NOT NULL THEN
                RAISE EXCEPTION 'Intervalo de % dias desde o último parto desta matriz (menos de %): confira o brinco e a data. Se estiver certo, peça a quem tem permissão de aprovação para lançar forçado.',
                    abs(v_data_evento - v_ult_parto), v_regra.intervalo_entre_partos_min_dias USING ERRCODE = 'P0001';
            END IF;
            IF v_cobertura IS NOT NULL AND v_data_evento - v_cobertura < v_regra.parto_min_dias THEN
                RAISE EXCEPTION 'Parto com % dias desde a cobertura (menos de %): classifique como Aborto ou corrija a data. Se estiver certo, peça a quem tem permissão de aprovação para lançar forçado.',
                    v_data_evento - v_cobertura, v_regra.parto_min_dias USING ERRCODE = 'P0001';
            END IF;
        END IF;
    END IF;

    -- PCT-32 (REP-13): toque Prenha concluído antes do mínimo de dias desde a cobertura para o método (parâmetros da fazenda:
    -- diasMinDiagnosticoUltrassom 28 e diasMinDiagnosticoPalpacao 45). Aprovação pode forçar ("forcar": true).
    IF v_tipo = 'Palpação' AND p_resultado = 'Prenha' AND v_valida_regras
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND (p_repro_payload->>'metodo_diagnostico') IS NOT NULL THEN
        DECLARE
            v_met_min int; v_desde int; v_met text := lower(p_repro_payload->>'metodo_diagnostico');
        BEGIN
            v_met_min := CASE WHEN v_met LIKE '%ultra%' THEN public.fn_pecuaria_parametro(v_auth_tenant, 'diasMinDiagnosticoUltrassom', 14, 60, 28, v_fazenda)::int
                              WHEN v_met LIKE '%palpa%' THEN public.fn_pecuaria_parametro(v_auth_tenant, 'diasMinDiagnosticoPalpacao', 30, 90, 45, v_fazenda)::int END;
            IF v_met_min IS NOT NULL THEN
                v_desde := CASE WHEN v_dias IS NOT NULL AND v_dias > 0 THEN v_dias
                                WHEN v_cobertura IS NOT NULL THEN v_data_evento - v_cobertura
                                ELSE (SELECT v_data_evento - max(e.data_evento) FROM eventos_reprodutivos e
                                       WHERE e.tenant_id = v_auth_tenant AND e.animal_id = p_animal_id AND e.deleted_at IS NULL
                                         AND e.tipo_evento IN ('IATF', 'Monta') AND COALESCE(e.status, 'completed') = 'completed'
                                         AND (v_event_id IS NULL OR e.id <> v_event_id)
                                         AND e.data_evento <= v_data_evento AND e.data_evento >= v_data_evento - v_regra.cobertura_ate_parto_max_dias) END;
                IF v_desde IS NOT NULL AND v_desde < v_met_min THEN
                    IF v_forcar AND auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'approve') THEN
                        RAISE EXCEPTION 'Acesso Negado: lançar toque fora da regra exige permissão de aprovação em Reprodução.';
                    END IF;
                    IF NOT v_forcar THEN
                        RAISE EXCEPTION 'Toque prenha com % dias desde a cobertura: o mínimo para este método é % dias (configurado na fazenda). Aguarde, ou peça a quem tem permissão de aprovação para lançar forçado.',
                            v_desde, v_met_min USING ERRCODE = 'P0001';
                    END IF;
                END IF;
            END IF;
        END;
    END IF;

    IF v_dias IS NOT NULL AND (v_dias < 0 OR v_dias > v_regra.toque_max_dias) THEN
        RAISE EXCEPTION 'Dias de gestação inválidos (0 a %).', v_regra.toque_max_dias;
    END IF;
    IF NULLIF(p_repro_payload->>'peso_nascimento', '') IS NOT NULL
       AND ((p_repro_payload->>'peso_nascimento')::NUMERIC <= 0 OR (p_repro_payload->>'peso_nascimento')::NUMERIC > v_regra.peso_nascer_max_kg) THEN
        RAISE EXCEPTION 'Peso ao nascer inválido (0 a % kg).', v_regra.peso_nascer_max_kg;
    END IF;

    IF v_cobertura IS NULL THEN
        IF v_tipo IN ('IATF', 'Monta') THEN
            v_cobertura := v_data_evento;
        ELSIF v_tipo = 'Palpação' AND p_resultado = 'Prenha' THEN
            IF v_dias IS NOT NULL AND v_dias > 0 THEN
                v_cobertura := v_data_evento - v_dias;
            ELSE
                SELECT data_evento INTO v_cobertura
                  FROM eventos_reprodutivos
                 WHERE animal_id = p_animal_id
                   AND tenant_id = v_auth_tenant
                   AND deleted_at IS NULL
                   AND tipo_evento IN ('IATF', 'Monta')
                   AND COALESCE(status, 'completed') = 'completed'
                   AND data_evento <= v_data_evento
                   AND data_evento >= v_data_evento - v_regra.cobertura_ate_parto_max_dias
                   AND (v_event_id IS NULL OR id <> v_event_id)
                 ORDER BY data_evento DESC
                 LIMIT 1;
                IF v_cobertura IS NULL AND p_event_id IS NULL AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
                   AND NULLIF(p_repro_payload->>'data_parto_previsto', '') IS NULL THEN
                    RAISE EXCEPTION 'GESTACAO_SEM_IDADE: a matriz % não tem cobertura registrada. Informe os dias de gestação vistos no toque para calcular o parto previsto.',
                        COALESCE(v_animal.brinco, p_animal_id::text) USING ERRCODE = 'P0001';
                END IF;
            END IF;
        END IF;
    END IF;

    IF v_tem_produtos THEN
        FOR v_produto IN SELECT * FROM jsonb_array_elements(p_produtos)
        LOOP
            v_qtd := (v_produto->>'quantidade')::NUMERIC;
            IF v_qtd IS NULL OR v_qtd <= 0 THEN
                RAISE EXCEPTION 'Quantidade do fármaco deve ser maior que zero.';
            END IF;
            SELECT COALESCE(NULLIF(custo_medio, 0), (v_produto->>'custo_medio')::NUMERIC, (v_produto->>'valor_unitario')::NUMERIC, 0),
                   is_storable, nome
              INTO v_custo_unit, v_is_storable, v_prod_nome
              FROM produtos
             WHERE id = (v_produto->>'produto_id')::UUID AND tenant_id = v_auth_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Fármaco não encontrado no cadastro de produtos.';
            END IF;
            -- Baixa de estoque só acontece com depósito: sem ele o fármaco seria "aplicado" sem sair do estoque.
            IF v_is_storable = TRUE AND NULLIF(v_produto->>'deposito_id', '') IS NULL THEN
                RAISE EXCEPTION 'Informe o depósito de onde sai o fármaco "%" para dar baixa no estoque.', COALESCE(v_prod_nome, 'selecionado');
            END IF;
            v_total_custo_repro := v_total_custo_repro + v_qtd * COALESCE(v_custo_unit, 0);
        END LOOP;
    END IF;

    IF v_event_id IS NOT NULL AND v_substituir THEN
        PERFORM public.reproducao_estornar_produtos(v_event_id, v_auth_tenant);
    END IF;

    IF v_event_id IS NOT NULL THEN
        UPDATE eventos_reprodutivos
        SET
            tipo_evento = v_tipo,
            status = p_repro_payload->>'status',
            resultado = p_repro_payload->>'resultado',
            ecc = NULLIF(p_repro_payload->>'ecc', '')::NUMERIC,
            touro = p_repro_payload->>'touro',
            touro_animal_id = NULLIF(p_repro_payload->>'touro_animal_id', '')::UUID,
            metodo_cobertura = COALESCE(NULLIF(p_repro_payload->>'metodo_cobertura', ''), metodo_cobertura),
            doadora_brinco = CASE WHEN p_repro_payload ? 'metodo_cobertura' THEN NULLIF(btrim(p_repro_payload->>'doadora_brinco'), '') ELSE doadora_brinco END,
            embriao_identificacao = CASE WHEN p_repro_payload ? 'metodo_cobertura' THEN NULLIF(btrim(p_repro_payload->>'embriao_identificacao'), '') ELSE embriao_identificacao END,
            protocolo_nome = CASE WHEN p_repro_payload ? 'protocolo_nome' THEN NULLIF(btrim(p_repro_payload->>'protocolo_nome'), '') ELSE protocolo_nome END,
            semen_produto_id = CASE WHEN p_repro_payload ? 'semen_produto_id' THEN NULLIF(p_repro_payload->>'semen_produto_id', '')::UUID ELSE semen_produto_id END,
            observacoes = p_repro_payload->>'observacoes',
            data_evento = v_data_evento,
            data_cobertura = v_cobertura,
            data_parto_previsto = NULLIF(p_repro_payload->>'data_parto_previsto', '')::DATE,
            custo = CASE WHEN v_tem_produtos OR v_substituir THEN v_total_custo_repro ELSE custo END,
            dias_gestacao = v_dias,
            tecnico = p_repro_payload->>'tecnico',
            partida_semen = p_repro_payload->>'partida_semen',
            metodo_diagnostico = p_repro_payload->>'metodo_diagnostico',
            numero_fetos = p_repro_payload->>'numero_fetos',
            peso_nascimento = NULLIF(p_repro_payload->>'peso_nascimento', '')::NUMERIC,
            retencao_placenta = COALESCE((p_repro_payload->>'retencao_placenta')::BOOLEAN, false),
            dificuldade_parto = NULLIF(p_repro_payload->>'dificuldade_parto', '')::INT,
            teat_sealant = COALESCE((p_repro_payload->>'teat_sealant')::BOOLEAN, false),
            periodo_secagem = NULLIF(p_repro_payload->>'periodo_secagem', '')::INT,
            -- A lista de crias cadastradas (id_cria) é mantida por reproducao_registrar_crias.
            sexo_cria = COALESCE(p_repro_payload->>'sexo_cria', CASE WHEN v_tipo = 'Parto' THEN sexo_cria END),
            id_cria = COALESCE(p_repro_payload->>'id_cria', CASE WHEN v_tipo = 'Parto' THEN id_cria END)
        WHERE id = v_event_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Evento reprodutivo não encontrado ou já excluído.';
        END IF;
    ELSE
        INSERT INTO eventos_reprodutivos (
            animal_id, tipo_evento, status, resultado, ecc, touro, observacoes,
            data_evento, data_cobertura, data_parto_previsto, custo,
            dias_gestacao, tecnico, partida_semen, metodo_diagnostico, numero_fetos,
            peso_nascimento, retencao_placenta, dificuldade_parto, teat_sealant,
            periodo_secagem, sexo_cria, id_cria,
            touro_animal_id, semen_produto_id,
            metodo_cobertura, doadora_brinco, embriao_identificacao, protocolo_nome,
            tenant_id, fazenda_id
        )
        VALUES (
            p_animal_id,
            v_tipo,
            COALESCE(p_repro_payload->>'status', 'completed'),
            p_repro_payload->>'resultado',
            NULLIF(p_repro_payload->>'ecc', '')::NUMERIC,
            p_repro_payload->>'touro',
            p_repro_payload->>'observacoes',
            v_data_evento,
            v_cobertura,
            NULLIF(p_repro_payload->>'data_parto_previsto', '')::DATE,
            v_total_custo_repro,
            v_dias,
            p_repro_payload->>'tecnico',
            p_repro_payload->>'partida_semen',
            p_repro_payload->>'metodo_diagnostico',
            p_repro_payload->>'numero_fetos',
            NULLIF(p_repro_payload->>'peso_nascimento', '')::NUMERIC,
            COALESCE((p_repro_payload->>'retencao_placenta')::BOOLEAN, false),
            NULLIF(p_repro_payload->>'dificuldade_parto', '')::INT,
            COALESCE((p_repro_payload->>'teat_sealant')::BOOLEAN, false),
            NULLIF(p_repro_payload->>'periodo_secagem', '')::INT,
            p_repro_payload->>'sexo_cria',
            p_repro_payload->>'id_cria',
            NULLIF(p_repro_payload->>'touro_animal_id', '')::UUID,
            NULLIF(p_repro_payload->>'semen_produto_id', '')::UUID,
            NULLIF(p_repro_payload->>'metodo_cobertura', ''),
            NULLIF(btrim(p_repro_payload->>'doadora_brinco'), ''),
            NULLIF(btrim(p_repro_payload->>'embriao_identificacao'), ''),
            NULLIF(btrim(p_repro_payload->>'protocolo_nome'), ''),
            v_auth_tenant,
            v_fazenda
        ) RETURNING id INTO v_event_id;
    END IF;

    -- REP-07: uma linha por cria (gemelar, natimorto em parto gemelar, sem brinco). O atalho antigo de
    -- cria única (criar_bezerro + id_cria) continua valendo para quem ainda envia assim (fila offline).
    IF v_tipo = 'Parto' AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed' THEN
        v_crias := CASE
            WHEN jsonb_typeof(p_repro_payload->'crias') = 'array' THEN p_repro_payload->'crias'
            WHEN COALESCE((p_repro_payload->>'criar_bezerro')::BOOLEAN, false)
                 AND NULLIF(btrim(COALESCE(p_repro_payload->>'id_cria', '')), '') IS NOT NULL
                THEN jsonb_build_array(jsonb_build_object(
                        'brinco', p_repro_payload->>'id_cria', 'sexo', p_repro_payload->>'sexo_cria',
                        'peso_nascimento', p_repro_payload->>'peso_nascimento', 'vivo', true))
        END;
        PERFORM public.reproducao_registrar_crias(
            v_event_id, v_auth_tenant, v_crias,
            COALESCE((p_repro_payload->>'cadastrar_crias')::BOOLEAN, true),
            NULLIF(btrim(COALESCE(p_repro_payload->>'touro', '')), ''));
    END IF;

    PERFORM public.recalcular_fase_reprodutiva(p_animal_id, v_auth_tenant);

    IF v_tem_produtos THEN
        FOR v_produto IN SELECT * FROM jsonb_array_elements(p_produtos)
        LOOP
            SELECT id, is_storable, nome, custo_medio,
                   COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0) AS carencia_abate,
                   COALESCE(carencia_leite_dias, 0) AS carencia_leite
              INTO v_produto_db
              FROM produtos
             WHERE id = (v_produto->>'produto_id')::UUID AND tenant_id = v_auth_tenant;

            v_qtd := (v_produto->>'quantidade')::NUMERIC;
            v_custo_unit := COALESCE(NULLIF(v_produto_db.custo_medio, 0), (v_produto->>'custo_medio')::NUMERIC, (v_produto->>'valor_unitario')::NUMERIC, 0);
            v_carencia := COALESCE(v_produto_db.carencia_abate, 0);
            v_deposito := NULLIF(v_produto->>'deposito_id', '')::UUID;
            v_sa_id := NULL;
            v_sanidade_id := NULL;
            -- REP-12: dose de sêmen sai do estoque e soma no custo do evento, mas NÃO é medicamento: sem linha de sanidade nem carência.
            SELECT EXISTS (
                SELECT 1 FROM produtos pr JOIN categorias_sistema cs ON cs.id IN (pr.categoria_id, pr.subcategoria_id)
                 WHERE pr.id = v_produto_db.id AND lower(translate(cs.nome, 'êéÊÉ', 'eeEE')) LIKE 'semen%'
            ) INTO v_eh_semen;

            IF v_deposito IS NOT NULL AND NOT EXISTS (
                SELECT 1 FROM depositos WHERE id = v_deposito AND tenant_id = v_auth_tenant
            ) THEN
                RAISE EXCEPTION 'Depósito inválido para a baixa de estoque.';
            END IF;

            -- D-10: o fármaco custa o custo médio do produto NA DATA do evento (lançamento retroativo),
            -- como no manejo sanitário. Sem histórico até a data, vale o custo atual (nunca zero).
            v_retro := FALSE;
            v_terceiros := v_deposito IS NOT NULL AND public.fn_deposito_de_terceiros(v_deposito);
            IF NOT v_terceiros AND v_data_evento < v_hoje THEN
                SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
                  FROM public.fn_custo_medio_em_info(v_auth_tenant, v_produto_db.id, v_deposito, v_data_evento) i;
                IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
                    v_custo_unit := v_cm_data;
                    v_retro := TRUE;
                END IF;
            END IF;

            IF NOT v_eh_semen THEN
                -- A carência do produto vale para a matriz tratada (abate e leite), como no manejo sanitário.
                INSERT INTO sanidade (
                    produto, produto_id, dose, data_manejo, animal_id, status, observacao, tenant_id, fazenda_id,
                    tipo, titulo, carencia_dias, carencia_abate_dias, carencia_leite_dias, deposito_id, veterinario
                ) VALUES (
                    COALESCE(v_produto_db.nome, 'Produto'),
                    v_produto_db.id,
                    v_qtd || ' un',
                    v_data_evento,
                    p_animal_id,
                    'REALIZADO',
                    'Fármaco aplicado em manejo reprodutivo [REF:' || v_event_id || ']',
                    v_auth_tenant,
                    v_fazenda,
                    'medicamento',
                    'Manejo reprodutivo — ' || COALESCE(v_tipo, 'evento'),
                    v_carencia, v_carencia, COALESCE(v_produto_db.carencia_leite, 0),
                    v_deposito,
                    NULLIF(p_repro_payload->>'tecnico', '')
                ) RETURNING id INTO v_sanidade_id;

                INSERT INTO sanidade_animais (
                    sanidade_id, animal_id, produto_id, quantidade_dose, valor_unitario_aplicado,
                    data_aplicacao, valor_total_aplicado, tenant_id, fazenda_id
                ) VALUES (
                    v_sanidade_id, p_animal_id, v_produto_db.id, v_qtd, v_custo_unit,
                    v_data_evento, v_qtd * v_custo_unit, v_auth_tenant, v_fazenda
                ) RETURNING id INTO v_sa_id;
            END IF;
            v_custo_final := v_custo_unit;

            IF v_produto_db.is_storable = TRUE AND v_deposito IS NOT NULL THEN
                IF v_retro THEN
                    PERFORM set_config('tauze.manter_custo', '1', true);
                END IF;
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                    quantidade, custo_unitario, data_movimentacao,
                    origem_destino, responsavel
                ) VALUES (
                    v_auth_tenant, v_fazenda, v_produto_db.id, v_deposito, 'SAIDA',
                    v_qtd, v_custo_unit, v_data_evento,
                    'Manejo Reprodutivo [REF:' || v_event_id || ']: ' || COALESCE(v_produto_db.nome, 'Fármaco'),
                    v_responsavel
                );
                PERFORM set_config('tauze.manter_custo', '', true);
                -- O animal leva o MESMO custo que o razão gravou (o gatilho do estoque decide o custo da
                -- saída; em depósito de terceiros é zero).
                SELECT m.custo_unitario INTO v_custo_final
                  FROM movimentacoes_estoque m
                 WHERE m.tenant_id = v_auth_tenant AND m.tipo = 'SAIDA' AND m.produto_id = v_produto_db.id
                   AND m.origem_destino LIKE '%[REF:' || v_event_id || ']%'
                 ORDER BY m.created_at DESC LIMIT 1;
                v_custo_final := COALESCE(v_custo_final, v_custo_unit);
            ELSIF v_terceiros THEN
                v_custo_final := 0;
            END IF;

            -- O gatilho trg_auto_custo_sanidade_animais troca o valor do INSERT pela média atual dos
            -- saldos; este UPDATE só das colunas valor_* não o dispara e deixa o custo certo.
            UPDATE sanidade_animais
               SET valor_unitario_aplicado = v_custo_final, valor_total_aplicado = v_qtd * v_custo_final
             WHERE id = v_sa_id;
            v_total_final := v_total_final + v_qtd * v_custo_final;
        END LOOP;

        UPDATE eventos_reprodutivos SET custo = v_total_final WHERE id = v_event_id AND tenant_id = v_auth_tenant;
    END IF;

    RETURN v_event_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.executar_etapa_protocolo(p_etapa_id uuid, p_tenant_id uuid, p_fazenda_id uuid, p_data_realizada date, p_notas text, p_aplicados uuid[], p_pulados jsonb DEFAULT '[]'::jsonb, p_resultados jsonb DEFAULT '{}'::jsonb, p_farmacos jsonb DEFAULT NULL::jsonb, p_reagendar boolean DEFAULT false, p_ia jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant        uuid := p_tenant_id;
    v_hoje          date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_etapa         RECORD;
    v_ativos        uuid[];
    v_aplicados     uuid[];
    v_pulados_ids   uuid[];
    v_animal        uuid;
    v_tipo_evento   text;
    v_diag          boolean;
    v_res           text;
    v_motivo        text;
    v_n             int;
    v_cobertura     date;
    v_farm          jsonb;
    v_payload       json;
    v_fazenda       uuid;
    v_restantes     int;
    v_ativos_rest   int;
    v_concluido     boolean := false;
    v_ref           text;
    v_dias_gest     int;
    v_touro         text;
    v_partida       text;
    v_tec_ia        text;
    v_resj          jsonb;
    v_dias          int;
    v_metodo        text;
    v_tec_diag      text;
    v_dados         jsonb := '{}'::jsonb;
    v_inaptas       text;
    v_encerradas    int := 0;
    v_ia            jsonb;
    v_ia_exc        jsonb;
    v_touro_id      uuid;
    v_touro_brinco  text;
    v_semen_id      uuid;
    v_semen         RECORD;
    v_deposito      uuid;
    v_evento_id     uuid;
    v_custo         numeric;
    v_cm_data       numeric;
    v_tem_hist      boolean;
    v_retro         boolean;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para executar etapas de protocolo.';
    END IF;
    -- Gravações em `sanidade` feitas aqui já foram autorizadas pela permissão de Reprodução (SAN-03).
    PERFORM set_config('tauze.origem_reproducao', '1', true);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT e.id, e.protocolo_id, e.nome_etapa, e.dia_relativo, e.data_prevista, e.tipo_acao,
           e.obrigatorio, e.ordem, e.status AS etapa_status, e.farmacos, e.publico, e.encerra_prenhas,
           p.nome AS prot_nome, p.status AS prot_status, p.fazenda_id AS prot_fazenda,
           p.tecnico_resp, p.data_inicio AS prot_inicio
      INTO v_etapa
      FROM protocolo_etapas e
      JOIN protocolos_reprodutivos p ON p.id = e.protocolo_id
     WHERE e.id = p_etapa_id AND p.tenant_id = v_tenant
       FOR UPDATE OF e;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Etapa não encontrada.';
    END IF;
    IF v_etapa.prot_status <> 'ativo' THEN
        RAISE EXCEPTION 'O protocolo não está ativo (status: %).', v_etapa.prot_status;
    END IF;
    IF v_etapa.etapa_status <> 'pendente' THEN
        RAISE EXCEPTION 'Etapa já foi executada ou cancelada por outro usuário.';
    END IF;
    IF p_data_realizada IS NULL THEN
        RAISE EXCEPTION 'Informe a data de realização.';
    END IF;
    IF p_data_realizada > v_hoje THEN
        RAISE EXCEPTION 'Data futura não permitida (%). Execute a etapa no dia em que ela acontecer.', p_data_realizada;
    END IF;
    IF p_data_realizada < v_etapa.prot_inicio THEN
        RAISE EXCEPTION 'A data de realização não pode ser anterior ao início do protocolo (%).', v_etapa.prot_inicio;
    END IF;
    IF EXISTS (SELECT 1 FROM protocolo_etapas x
                WHERE x.protocolo_id = v_etapa.protocolo_id AND x.ordem < v_etapa.ordem
                  AND x.status = 'pendente' AND x.obrigatorio) THEN
        RAISE EXCEPTION 'Execute antes as etapas anteriores do protocolo.';
    END IF;

    v_fazenda := COALESCE(p_fazenda_id, v_etapa.prot_fazenda);
    -- Dados da inseminação (só etapa de IA): touro, partida do sêmen e inseminador de verdade.
    -- Sem eles o bezerro nascia sem pai e não havia como medir concepção por touro/partida.
    v_diag := v_etapa.tipo_acao = 'diagnostico';
    v_ref  := '[PROTOCOLO:' || v_etapa.protocolo_id || ']';
    v_tipo_evento := CASE v_etapa.tipo_acao WHEN 'ia' THEN 'IATF' WHEN 'diagnostico' THEN 'Palpação' ELSE 'Protocolo' END;

    -- Animal que saiu do rebanho (vendido, morto, excluído...) sai do protocolo: não entra na lista
    -- e não deixa agenda pendente para trás.
    UPDATE protocolo_animais pa
       SET status = 'excluido', motivo_saida = 'Saiu do rebanho', etapa_saida_id = p_etapa_id,
           observacoes = 'Saiu do rebanho antes da etapa "' || v_etapa.nome_etapa || '"'
      FROM animais a
     WHERE pa.protocolo_id = v_etapa.protocolo_id AND pa.status = 'ativo'
       AND a.id = pa.animal_id
       AND (a.deleted_at IS NOT NULL OR upper(COALESCE(a.status, '')) NOT IN ('ATIVO', 'QUARENTENA'));
    UPDATE eventos_reprodutivos ev SET deleted_at = now()
     WHERE ev.tenant_id = v_tenant AND ev.deleted_at IS NULL AND COALESCE(ev.status, 'pending') <> 'completed'
       AND ev.protocolo_etapa_id IN (SELECT id FROM protocolo_etapas WHERE protocolo_id = v_etapa.protocolo_id)
       AND ev.animal_id IN (SELECT animal_id FROM protocolo_animais
                             WHERE protocolo_id = v_etapa.protocolo_id AND status = 'excluido'
                               AND etapa_saida_id = p_etapa_id AND motivo_saida = 'Saiu do rebanho');
    UPDATE sanidade s SET status = 'CANCELADO', updated_at = now()
     WHERE s.tenant_id = v_tenant AND s.status = 'PENDENTE' AND s.deleted_at IS NULL
       AND s.observacao LIKE '%' || v_ref || '%'
       AND s.animal_id IN (SELECT animal_id FROM protocolo_animais
                            WHERE protocolo_id = v_etapa.protocolo_id AND status = 'excluido'
                              AND etapa_saida_id = p_etapa_id AND motivo_saida = 'Saiu do rebanho');

    -- Animais ainda no protocolo × listas informadas. Etapa condicionada ao diagnóstico (REP-04):
    -- fármaco e IA "só nas vazias" exigem toque Vazia (duvidosa não recebe prostaglandina); o
    -- re-diagnóstico "das vazias" inclui também a duvidosa e a que ficou sem resultado.
    SELECT COALESCE(array_agg(pa.animal_id), ARRAY[]::uuid[]) INTO v_ativos
      FROM protocolo_animais pa
     WHERE pa.protocolo_id = v_etapa.protocolo_id AND pa.status = 'ativo'
       AND CASE v_etapa.publico
             WHEN 'VAZIAS'  THEN CASE WHEN v_diag THEN COALESCE(pa.resultado_final, '') <> 'Prenha'
                                      ELSE pa.resultado_final = 'Vazia' END
             WHEN 'PRENHAS' THEN pa.resultado_final = 'Prenha'
             ELSE true END;

    SELECT COALESCE(array_agg(DISTINCT x), ARRAY[]::uuid[]) INTO v_aplicados
      FROM unnest(COALESCE(p_aplicados, ARRAY[]::uuid[])) x WHERE x IS NOT NULL;
    SELECT COALESCE(array_agg(DISTINCT (e->>'animal_id')::uuid), ARRAY[]::uuid[]) INTO v_pulados_ids
      FROM jsonb_array_elements(COALESCE(NULLIF(p_pulados, 'null'::jsonb), '[]'::jsonb)) e
     WHERE NULLIF(e->>'animal_id', '') IS NOT NULL;

    IF EXISTS (SELECT 1 FROM unnest(v_aplicados) x WHERE x <> ALL (v_ativos))
       OR EXISTS (SELECT 1 FROM unnest(v_pulados_ids) x WHERE x <> ALL (v_ativos)) THEN
        RAISE EXCEPTION 'A lista contém animais que não estão mais ativos ou não fazem parte desta etapa. Atualize a tela.';
    END IF;
    IF v_aplicados && v_pulados_ids THEN
        RAISE EXCEPTION 'Um animal não pode ser aplicado e pulado ao mesmo tempo.';
    END IF;
    IF EXISTS (SELECT 1 FROM unnest(v_ativos) x WHERE x <> ALL (v_aplicados) AND x <> ALL (v_pulados_ids)) THEN
        RAISE EXCEPTION 'Todos os animais ativos do protocolo precisam ser marcados como aplicados ou pulados.';
    END IF;

    -- Diagnóstico: resultado obrigatório por animal.
    IF v_diag THEN
        FOREACH v_animal IN ARRAY v_aplicados LOOP
            -- Formato novo: {"<animal>": {"resultado","dias_gestacao","metodo","tecnico"}}; o antigo (texto) continua valendo.
            v_resj := p_resultados->(v_animal::text);
            IF v_resj IS NULL OR jsonb_typeof(v_resj) <> 'object' THEN
                v_resj := jsonb_build_object('resultado', p_resultados->>(v_animal::text));
            END IF;
            v_res := COALESCE(v_resj->>'resultado', '');
            IF v_res NOT IN ('Prenha', 'Vazia', 'Duvidosa') THEN
                RAISE EXCEPTION 'Informe o resultado (Prenha, Vazia ou Duvidosa) de todos os animais diagnosticados.';
            END IF;
            v_dias := CASE WHEN v_res = 'Prenha' THEN NULLIF(btrim(COALESCE(v_resj->>'dias_gestacao', '')), '')::int END;
            IF v_dias IS NOT NULL AND v_dias NOT BETWEEN 25 AND (public.fn_regras_do_animal(v_animal)).toque_max_dias THEN
                RAISE EXCEPTION 'Idade da gestação inválida para a matriz % (25 a % dias).',
                    (SELECT brinco FROM animais WHERE id = v_animal), (public.fn_regras_do_animal(v_animal)).toque_max_dias;
            END IF;
            -- Cobertura: idade informada pelo veterinário; sem ela, a última IATF/monta do animal (qualquer
            -- origem) nos 150 dias anteriores. Sem nenhuma das duas a previsão de parto seria chute.
            v_cobertura := NULL;
            IF v_res = 'Prenha' THEN
                IF v_dias IS NOT NULL THEN
                    v_cobertura := p_data_realizada - v_dias;
                ELSE
                    SELECT max(ev.data_evento) INTO v_cobertura
                      FROM eventos_reprodutivos ev
                     WHERE ev.animal_id = v_animal AND ev.tenant_id = v_tenant AND ev.deleted_at IS NULL
                       AND ev.tipo_evento IN ('IATF', 'Monta') AND COALESCE(ev.status, 'completed') = 'completed'
                       AND ev.data_evento BETWEEN p_data_realizada - 150 AND p_data_realizada;
                    IF v_cobertura IS NULL THEN
                        RAISE EXCEPTION 'Informe a idade da gestação (dias) da matriz %: ela está prenha e não tem inseminação nem monta lançada nos últimos 150 dias.',
                            (SELECT brinco FROM animais WHERE id = v_animal);
                    END IF;
                    v_dias := p_data_realizada - v_cobertura;
                END IF;
            END IF;
            -- BOV-B-09: toque prenha antes do mínimo de dias do método (mesma regra do lançamento manual).
            IF v_res = 'Prenha' AND NULLIF(btrim(COALESCE(v_resj->>'metodo', '')), '') IS NOT NULL THEN
                DECLARE
                    v_met text := lower(v_resj->>'metodo');
                    v_min int;
                    v_desde int;
                BEGIN
                    v_min := CASE WHEN v_met LIKE '%ultra%' THEN public.fn_pecuaria_parametro(v_tenant, 'diasMinDiagnosticoUltrassom', 14, 60, 28, p_fazenda_id)::int
                                  WHEN v_met LIKE '%palpa%' THEN public.fn_pecuaria_parametro(v_tenant, 'diasMinDiagnosticoPalpacao', 30, 90, 45, p_fazenda_id)::int END;
                    SELECT p_data_realizada - max(ev.data_evento) INTO v_desde
                      FROM eventos_reprodutivos ev
                     WHERE ev.animal_id = v_animal AND ev.tenant_id = v_tenant AND ev.deleted_at IS NULL
                       AND ev.tipo_evento IN ('IATF', 'Monta') AND COALESCE(ev.status, 'completed') = 'completed'
                       AND ev.data_evento BETWEEN p_data_realizada - 150 AND p_data_realizada;
                    v_desde := COALESCE(v_desde, v_dias);
                    IF v_min IS NOT NULL AND v_desde < v_min THEN
                        IF COALESCE(v_resj->>'forcar', '') <> 'true' THEN
                            RAISE EXCEPTION 'Matriz %: toque prenha com % dias desde a cobertura; o mínimo para este método é % dias. Aguarde, ou peça a quem tem permissão de aprovação para lançar forçado.',
                                (SELECT brinco FROM animais WHERE id = v_animal), v_desde, v_min;
                        ELSIF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'approve') THEN
                            RAISE EXCEPTION 'Acesso Negado: lançar toque fora da regra exige permissão de aprovação em Reprodução.';
                        END IF;
                    END IF;
                END;
            END IF;
            v_dados := v_dados || jsonb_build_object(v_animal::text, jsonb_build_object(
                'resultado', v_res, 'dias', v_dias, 'cobertura', v_cobertura,
                'metodo', left(NULLIF(btrim(COALESCE(v_resj->>'metodo', '')), ''), 60),
                'tecnico', left(NULLIF(btrim(COALESCE(v_resj->>'tecnico', '')), ''), 80)));
        END LOOP;
    END IF;

    -- Prostaglandina e inseminação em fêmea prenha são perda certa: confere pelo histórico da matriz,
    -- não só pelo diagnóstico deste protocolo.
    IF cardinality(v_aplicados) > 0
       AND (v_etapa.tipo_acao = 'ia' OR (v_etapa.tipo_acao = 'farmaco' AND v_etapa.publico = 'VAZIAS')) THEN
        -- BOV-B-01: na inseminação valem as mesmas regras do lançamento de IATF (prenhez, pós-parto, idade e peso).
        v_inaptas := public.fn_matrizes_inaptas_mensagem(v_tenant, v_aplicados, p_data_realizada,
            CASE WHEN v_etapa.tipo_acao = 'ia' THEN ARRAY['PRENHA', 'POS_PARTO', 'IDADE', 'PESO'] ELSE ARRAY['PRENHA'] END);
        IF v_inaptas IS NOT NULL THEN
            RAISE EXCEPTION 'Esta etapa não pode ser aplicada nestas matrizes. % Marque-as como puladas ou corrija o histórico.', v_inaptas;
        END IF;
    END IF;

    -- Fármacos (etapa de fármaco): produto/dose do que foi realmente aplicado.
    IF v_etapa.tipo_acao = 'farmaco' THEN
        v_farm := CASE WHEN p_farmacos IS NOT NULL AND jsonb_typeof(p_farmacos) = 'array'
                            AND jsonb_array_length(p_farmacos) > 0
                       THEN p_farmacos ELSE v_etapa.farmacos END;
        IF cardinality(v_aplicados) > 0 AND (v_farm IS NULL OR jsonb_array_length(v_farm) = 0) THEN
            RAISE EXCEPTION 'Informe o fármaco (produto, dose e depósito) aplicado nesta etapa.';
        END IF;

        -- Lembretes PENDENTES desta etapa saem de cena (aplicados ganham registro real abaixo;
        -- pulados ficam cancelados). Só status: excluir logicamente exigiria permissão 'delete'.
        UPDATE sanidade s
           SET status = 'CANCELADO', updated_at = now()
         WHERE s.tenant_id = v_tenant AND s.status = 'PENDENTE' AND s.deleted_at IS NULL
           AND (s.observacao LIKE '%[ETAPA:' || p_etapa_id || ']%'
                OR (s.observacao LIKE '%' || v_ref || '%' AND s.observacao NOT LIKE '%[ETAPA:%'
                    AND s.titulo = v_etapa.nome_etapa));

        IF cardinality(v_aplicados) > 0 THEN
            IF v_fazenda IS NULL THEN
                RAISE EXCEPTION 'O protocolo não tem fazenda definida; selecione uma fazenda.';
            END IF;
            SELECT json_agg(json_build_object(
                       'animal_id',    a,
                       'titulo',       v_etapa.nome_etapa,
                       'tipo',         'medicamento',
                       'status',       'REALIZADO',
                       'data_manejo',  p_data_realizada,
                       'produto',      f->>'nome',
                       'produto_id',   NULLIF(f->>'produto_id', ''),
                       'dose',         NULLIF(btrim(COALESCE(f->>'dose', '') || ' ' || COALESCE(f->>'unidade', '')), ''),
                       'deposito_id',  NULLIF(f->>'deposito_id', ''),
                       'veterinario',  v_etapa.tecnico_resp,
                       'observacao',   'Protocolo Reprodutivo: ' || v_etapa.prot_nome || ' ' || v_ref
                                       || ' [ETAPA:' || p_etapa_id || '] (executada)'))
              INTO v_payload
              FROM unnest(v_aplicados) a
             CROSS JOIN jsonb_array_elements(v_farm) f
             WHERE btrim(COALESCE(f->>'nome', '')) <> '';
            IF v_payload IS NOT NULL THEN
                -- baixa de estoque, custo e carência por animal (mesma regra do manejo sanitário)
                PERFORM public.register_health_event(v_payload, v_tenant, v_fazenda);
            END IF;
        END IF;
    END IF;

    -- Aplicados: conclui o evento agendado ou cria o evento realizado.
    FOREACH v_animal IN ARRAY v_aplicados LOOP
        -- Gestação da RAÇA do animal (config da fazenda > referência > padrão da espécie), igual à tela de Reprodução.
        SELECT public.fn_dias_gestacao(a.raca, v_tenant, a.especie_id) INTO v_dias_gest FROM animais a WHERE a.id = v_animal;
        v_resj      := v_dados->(v_animal::text);
        v_res       := v_resj->>'resultado';
        v_dias      := (v_resj->>'dias')::int;
        v_cobertura := (v_resj->>'cobertura')::date;
        v_metodo    := v_resj->>'metodo';
        v_tec_diag  := v_resj->>'tecnico';

        -- BOV-B-01: touro, sêmen, partida e inseminador desta matriz (padrão da etapa + exceção).
        v_touro := NULL; v_partida := NULL; v_tec_ia := NULL; v_touro_id := NULL; v_semen_id := NULL; v_deposito := NULL;
        IF v_etapa.tipo_acao = 'ia' AND p_ia IS NOT NULL AND jsonb_typeof(p_ia) = 'object' THEN
            v_ia     := p_ia - 'excecoes';
            v_ia_exc := jsonb_strip_nulls(COALESCE(p_ia->'excecoes'->(v_animal::text), '{}'::jsonb));
            IF v_ia_exc ? 'touro_animal_id' OR v_ia_exc ? 'touro' THEN
                v_ia := v_ia - 'touro' - 'touro_animal_id';
            END IF;
            IF v_ia_exc ? 'semen_produto_id' THEN
                v_ia := v_ia - 'partida';
            END IF;
            v_ia := v_ia || v_ia_exc;
            v_touro    := NULLIF(btrim(COALESCE(v_ia->>'touro', '')), '');
            v_partida  := NULLIF(btrim(COALESCE(v_ia->>'partida', '')), '');
            v_tec_ia   := NULLIF(btrim(COALESCE(v_ia->>'tecnico', '')), '');
            v_touro_id := NULLIF(v_ia->>'touro_animal_id', '')::uuid;
            v_semen_id := NULLIF(v_ia->>'semen_produto_id', '')::uuid;
            v_deposito := NULLIF(v_ia->>'deposito_id', '')::uuid;
            IF v_touro_id IS NOT NULL THEN
                SELECT brinco INTO v_touro_brinco FROM animais
                 WHERE id = v_touro_id AND tenant_id = v_tenant AND deleted_at IS NULL
                   AND upper(left(COALESCE(sexo::text, ''), 1)) = 'M';
                IF NOT FOUND THEN
                    RAISE EXCEPTION 'Touro inválido: escolha um macho do rebanho.';
                END IF;
                v_touro := COALESCE(v_touro, v_touro_brinco);
            END IF;
            IF char_length(COALESCE(v_touro, '')) > 80 OR char_length(COALESCE(v_partida, '')) > 60
               OR char_length(COALESCE(v_tec_ia, '')) > 80 THEN
                RAISE EXCEPTION 'Touro, partida ou inseminador longo demais (máximo 80, 60 e 80 caracteres).';
            END IF;
        END IF;

        UPDATE eventos_reprodutivos
           SET status = 'completed',
               data_evento = p_data_realizada,
               resultado = COALESCE(v_res, resultado),
               data_cobertura = CASE WHEN v_etapa.tipo_acao = 'ia' THEN p_data_realizada
                                     ELSE COALESCE(v_cobertura, data_cobertura) END,
               dias_gestacao = COALESCE(v_dias, dias_gestacao),
               metodo_diagnostico = COALESCE(v_metodo, metodo_diagnostico),
               data_parto_previsto = CASE WHEN v_cobertura IS NOT NULL THEN v_cobertura + v_dias_gest
                                          WHEN v_etapa.tipo_acao = 'ia' THEN p_data_realizada + v_dias_gest
                                          ELSE data_parto_previsto END,
               touro_animal_id = COALESCE(v_touro_id, touro_animal_id),
               semen_produto_id = COALESCE(v_semen_id, semen_produto_id),
               metodo_cobertura = CASE WHEN v_etapa.tipo_acao = 'ia' THEN 'IATF' ELSE metodo_cobertura END,
               tecnico = COALESCE(v_tec_ia, v_tec_diag, tecnico, v_etapa.tecnico_resp),
               touro = COALESCE(v_touro, touro),
               partida_semen = COALESCE(v_partida, partida_semen)
         WHERE protocolo_etapa_id = p_etapa_id AND animal_id = v_animal AND tenant_id = v_tenant
           AND deleted_at IS NULL AND COALESCE(status, 'pending') <> 'completed';
        GET DIAGNOSTICS v_n = ROW_COUNT;

        -- PCT-32 (REP-21): etapa de fármaco/observação não gera mais um evento "Protocolo" por matriz (a Sanidade e as notas da etapa já registram).
        IF v_n = 0 AND v_tipo_evento <> 'Protocolo' THEN
            INSERT INTO eventos_reprodutivos (
                tenant_id, fazenda_id, animal_id, protocolo_etapa_id, tipo_evento, data_evento,
                status, resultado, observacoes, tecnico, data_cobertura, dias_gestacao, data_parto_previsto,
                touro, partida_semen, metodo_diagnostico, touro_animal_id, semen_produto_id, metodo_cobertura
            ) VALUES (
                v_tenant, v_fazenda, v_animal, p_etapa_id, v_tipo_evento, p_data_realizada,
                'completed', v_res,
                'Etapa "' || v_etapa.nome_etapa || '" do protocolo "' || v_etapa.prot_nome || '" ' || v_ref,
                COALESCE(v_tec_ia, v_tec_diag, v_etapa.tecnico_resp),
                CASE WHEN v_etapa.tipo_acao = 'ia' THEN p_data_realizada ELSE v_cobertura END,
                v_dias,
                CASE WHEN v_cobertura IS NOT NULL THEN v_cobertura + v_dias_gest
                     WHEN v_etapa.tipo_acao = 'ia' THEN p_data_realizada + v_dias_gest END,
                v_touro, v_partida, v_metodo, v_touro_id, v_semen_id,
                CASE WHEN v_etapa.tipo_acao = 'ia' THEN 'IATF' END
            );
        END IF;

        -- BOV-B-01: uma dose de sêmen por matriz sai do estoque (mesma regra de register_reproduction_event:
        -- depósito obrigatório no item estocável, custo médio na data, [REF:evento] para o estorno).
        IF v_semen_id IS NOT NULL THEN
            SELECT pr.id, pr.nome, pr.is_storable, pr.custo_medio INTO v_semen
              FROM produtos pr
             WHERE pr.id = v_semen_id AND pr.tenant_id = v_tenant AND pr.deleted_at IS NULL
               AND EXISTS (SELECT 1 FROM categorias_sistema cs
                            WHERE cs.id IN (pr.categoria_id, pr.subcategoria_id)
                              AND lower(translate(cs.nome, 'êéÊÉ', 'eeEE')) LIKE 'semen%');
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Sêmen não encontrado: escolha um produto da categoria Sêmen.';
            END IF;
            IF v_semen.is_storable AND v_deposito IS NULL THEN
                RAISE EXCEPTION 'Informe o depósito de onde sai o sêmen "%" para dar baixa no estoque.', v_semen.nome;
            END IF;
            IF v_deposito IS NOT NULL AND NOT EXISTS (SELECT 1 FROM depositos WHERE id = v_deposito AND tenant_id = v_tenant) THEN
                RAISE EXCEPTION 'Depósito inválido para a baixa de estoque.';
            END IF;

            SELECT id INTO v_evento_id FROM eventos_reprodutivos
             WHERE protocolo_etapa_id = p_etapa_id AND animal_id = v_animal AND tenant_id = v_tenant AND deleted_at IS NULL
             ORDER BY created_at DESC LIMIT 1;

            v_custo := COALESCE(v_semen.custo_medio, 0);
            v_retro := FALSE;
            IF v_deposito IS NOT NULL AND public.fn_deposito_de_terceiros(v_deposito) THEN
                v_custo := 0;
            ELSIF p_data_realizada < v_hoje THEN
                SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
                  FROM public.fn_custo_medio_em_info(v_tenant, v_semen_id, v_deposito, p_data_realizada) i;
                IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
                    v_custo := v_cm_data;
                    v_retro := TRUE;
                END IF;
            END IF;

            IF v_semen.is_storable AND v_deposito IS NOT NULL THEN
                IF v_retro THEN
                    PERFORM set_config('tauze.manter_custo', '1', true);
                END IF;
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                    quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel
                ) VALUES (
                    v_tenant, v_fazenda, v_semen_id, v_deposito, 'SAIDA',
                    1, v_custo, p_data_realizada,
                    'Manejo Reprodutivo [REF:' || v_evento_id || ']: ' || v_semen.nome,
                    COALESCE(v_tec_ia, v_etapa.tecnico_resp, 'Sistema Automático')
                );
                PERFORM set_config('tauze.manter_custo', '', true);
                SELECT m.custo_unitario INTO v_custo FROM movimentacoes_estoque m
                 WHERE m.tenant_id = v_tenant AND m.tipo = 'SAIDA' AND m.produto_id = v_semen_id
                   AND m.origem_destino LIKE '%[REF:' || v_evento_id || ']%'
                 ORDER BY m.created_at DESC LIMIT 1;
            END IF;
            UPDATE eventos_reprodutivos SET custo = COALESCE(v_custo, 0)
             WHERE id = v_evento_id AND tenant_id = v_tenant;
        END IF;

        IF v_etapa.tipo_acao = 'ia' THEN
            PERFORM public.recalcular_fase_reprodutiva(v_animal, v_tenant);
        END IF;

        IF v_diag THEN
            UPDATE protocolo_animais
               SET resultado_final = v_res, data_diagnostico = p_data_realizada
             WHERE protocolo_id = v_etapa.protocolo_id AND animal_id = v_animal;
            PERFORM public.recalcular_fase_reprodutiva(v_animal, v_tenant);

            -- Ressincronização: a prenha termina aqui; a agenda dela nas etapas seguintes é cancelada.
            IF v_etapa.encerra_prenhas AND v_res = 'Prenha' THEN
                UPDATE protocolo_animais
                   SET status = 'concluido', motivo_saida = 'Prenha', etapa_saida_id = p_etapa_id
                 WHERE protocolo_id = v_etapa.protocolo_id AND animal_id = v_animal;
                UPDATE eventos_reprodutivos SET deleted_at = now()
                 WHERE animal_id = v_animal AND tenant_id = v_tenant AND deleted_at IS NULL
                   AND COALESCE(status, 'pending') <> 'completed'
                   AND protocolo_etapa_id IN (SELECT id FROM protocolo_etapas
                                               WHERE protocolo_id = v_etapa.protocolo_id AND ordem > v_etapa.ordem);
                UPDATE sanidade SET status = 'CANCELADO', updated_at = now()
                 WHERE animal_id = v_animal AND tenant_id = v_tenant AND status = 'PENDENTE' AND deleted_at IS NULL
                   AND observacao LIKE '%' || v_ref || '%';
                v_encerradas := v_encerradas + 1;
            END IF;
        END IF;
    END LOOP;

    -- Etapa condicionada: quem não era do público não fica com evento agendado para trás.
    IF v_etapa.publico <> 'TODAS' THEN
        UPDATE eventos_reprodutivos SET deleted_at = now()
         WHERE protocolo_etapa_id = p_etapa_id AND tenant_id = v_tenant AND deleted_at IS NULL
           AND COALESCE(status, 'pending') <> 'completed'
           AND animal_id <> ALL (v_aplicados) AND animal_id <> ALL (v_pulados_ids);
    END IF;

    -- Pulados: descarta o evento desta etapa; em etapa obrigatória o animal sai do protocolo
    -- (não recebe as etapas seguintes: vaca sem implante no D0 não deve receber D8/IA).
    FOREACH v_animal IN ARRAY v_pulados_ids LOOP
        SELECT NULLIF(btrim(e->>'motivo'), '') INTO v_motivo
          FROM jsonb_array_elements(COALESCE(NULLIF(p_pulados, 'null'::jsonb), '[]'::jsonb)) e
         WHERE (e->>'animal_id')::uuid = v_animal LIMIT 1;
        v_motivo := COALESCE(v_motivo, 'Outro');

        UPDATE eventos_reprodutivos SET deleted_at = now()
         WHERE protocolo_etapa_id = p_etapa_id AND animal_id = v_animal AND tenant_id = v_tenant
           AND deleted_at IS NULL AND COALESCE(status, 'pending') <> 'completed';

        IF v_etapa.obrigatorio THEN
            UPDATE protocolo_animais
               SET status = 'excluido', motivo_saida = v_motivo, etapa_saida_id = p_etapa_id,
                   observacoes = 'Pulado na etapa "' || v_etapa.nome_etapa || '" — motivo: ' || v_motivo
             WHERE protocolo_id = v_etapa.protocolo_id AND animal_id = v_animal;

            UPDATE eventos_reprodutivos SET deleted_at = now()
             WHERE animal_id = v_animal AND tenant_id = v_tenant AND deleted_at IS NULL
               AND COALESCE(status, 'pending') <> 'completed'
               AND protocolo_etapa_id IN (SELECT id FROM protocolo_etapas
                                           WHERE protocolo_id = v_etapa.protocolo_id AND ordem > v_etapa.ordem);

            UPDATE sanidade SET status = 'CANCELADO', updated_at = now()
             WHERE animal_id = v_animal AND tenant_id = v_tenant AND status = 'PENDENTE' AND deleted_at IS NULL
               AND observacao LIKE '%' || v_ref || '%';
        ELSE
            UPDATE protocolo_animais
               SET observacoes = 'Pulado (etapa opcional) "' || v_etapa.nome_etapa || '" — motivo: ' || v_motivo
             WHERE protocolo_id = v_etapa.protocolo_id AND animal_id = v_animal;
        END IF;
    END LOOP;

    -- Etapa realizada.
    UPDATE protocolo_etapas
       SET status = 'realizada', data_realizada = p_data_realizada, notas = NULLIF(btrim(COALESCE(p_notas, '')), '')
     WHERE id = p_etapa_id;

    -- Etapa atrasada: reagenda as seguintes mantendo os intervalos entre elas.
    IF p_reagendar AND p_data_realizada > v_etapa.data_prevista THEN
        UPDATE protocolo_etapas e
           SET data_prevista = GREATEST(p_data_realizada, p_data_realizada + (e.dia_relativo - v_etapa.dia_relativo))
         WHERE e.protocolo_id = v_etapa.protocolo_id AND e.status = 'pendente' AND e.ordem > v_etapa.ordem;

        UPDATE eventos_reprodutivos ev
           SET data_evento = e.data_prevista
          FROM protocolo_etapas e
         WHERE ev.protocolo_etapa_id = e.id AND e.protocolo_id = v_etapa.protocolo_id
           AND e.status = 'pendente' AND e.ordem > v_etapa.ordem
           AND ev.tenant_id = v_tenant AND ev.deleted_at IS NULL AND COALESCE(ev.status, 'pending') <> 'completed';

        UPDATE sanidade s
           SET data_manejo = e.data_prevista, updated_at = now()
          FROM protocolo_etapas e
         WHERE e.protocolo_id = v_etapa.protocolo_id AND e.status = 'pendente' AND e.ordem > v_etapa.ordem
           AND s.tenant_id = v_tenant AND s.status = 'PENDENTE' AND s.deleted_at IS NULL
           AND (s.observacao LIKE '%[ETAPA:' || e.id || ']%'
                OR (s.observacao LIKE '%' || v_ref || '%' AND s.observacao NOT LIKE '%[ETAPA:%'
                    AND s.titulo = e.nome_etapa));
    END IF;

    -- Conclusão do protocolo: última etapa feita ou nenhum animal restante.
    SELECT count(*) INTO v_restantes FROM protocolo_etapas
     WHERE protocolo_id = v_etapa.protocolo_id AND status = 'pendente';
    SELECT count(*) INTO v_ativos_rest FROM protocolo_animais
     WHERE protocolo_id = v_etapa.protocolo_id AND status = 'ativo';
    IF v_restantes = 0 OR v_ativos_rest = 0 THEN
        UPDATE protocolo_etapas SET status = 'cancelada'
         WHERE protocolo_id = v_etapa.protocolo_id AND status = 'pendente';
        UPDATE protocolos_reprodutivos
           SET status = 'concluido', data_conclusao = p_data_realizada
         WHERE id = v_etapa.protocolo_id;
        v_concluido := true;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'aplicados', cardinality(v_aplicados),
        'pulados', cardinality(v_pulados_ids),
        'prenhas_encerradas', v_encerradas,
        'protocolo_concluido', v_concluido
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.reproducao_painel(p_fazenda_id uuid DEFAULT NULL::uuid, p_busca text DEFAULT NULL::text, p_perto_parto boolean DEFAULT false, p_limite integer DEFAULT 20, p_offset integer DEFAULT 0, p_event_ids uuid[] DEFAULT '{}'::uuid[], p_hoje date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje date := COALESCE(p_hoje, public.fn_hoje_tenant());
    v_alertar boolean := true;
    v_tem_estacao boolean;
    v_estacao_atual boolean;
    v_res jsonb;
    v_d_parto int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaPartoProximo', 1, 60, 15, p_fazenda_id)::int;
    v_d_diag  int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaDiagnosticoPendente', 15, 90, 30, p_fazenda_id)::int;
    v_d_vazia int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaVaziaSemCobertura', 7, 120, 21, p_fazenda_id)::int;
    v_d_pos   int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaPosPartoSemCobertura', 15, 180, 60, p_fazenda_id)::int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a reprodução.' USING ERRCODE = '42501';
    END IF;
    IF p_fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(p_fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
    END IF;

    -- REP-17: com estações cadastradas, "sem recobertura" só vale com uma estação em andamento.
    SELECT count(*) > 0, COALESCE(bool_or(e.data_inicio <= v_hoje AND (e.data_fim IS NULL OR e.data_fim >= v_hoje)), false)
      INTO v_tem_estacao, v_estacao_atual
      FROM estacoes_monta e
     WHERE e.deleted_at IS NULL
       AND ((p_fazenda_id IS NOT NULL AND e.fazenda_id = p_fazenda_id) OR (p_fazenda_id IS NULL AND e.tenant_id = v_tenant));
    IF v_tem_estacao THEN v_alertar := v_estacao_atual; END IF;

    WITH
    ev AS (
        SELECT e.id, e.animal_id, e.tipo_evento, e.resultado, e.data_evento, e.dias_gestacao, e.data_cobertura, e.created_at,
               a.brinco, a.raca, a.especie_id, sp.cobertura_ate_parto_max_dias AS cobertura_max, a.status AS animal_status, a.deleted_at AS animal_deleted,
               CASE
                 WHEN e.tipo_evento = 'Palpação' AND e.resultado = 'Prenha' THEN 'PRENHA'
                 WHEN e.tipo_evento = 'Palpação' AND e.resultado = 'Vazia' THEN 'VAZIA'
                 WHEN e.tipo_evento = 'Parto' AND e.resultado = 'Aborto' THEN 'ABORTO'
                 WHEN e.tipo_evento = 'Parto' THEN 'PARTO'
               END AS tipo,
               row_number() OVER (PARTITION BY e.animal_id ORDER BY e.data_evento NULLS FIRST, e.created_at, e.id) AS ord,
               (a.deleted_at IS NULL AND upper(COALESCE(a.status, 'ATIVO')) IN ('ATIVO', 'QUARENTENA')) AS animal_ativo
          FROM eventos_reprodutivos e
          JOIN animais a ON a.id = e.animal_id
          JOIN especies sp ON sp.id = a.especie_id
         WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
           AND e.animal_id IS NOT NULL
           AND (p_fazenda_id IS NULL OR e.fazenda_id = p_fazenda_id)
           AND auth_helpers.pode_fazenda(e.fazenda_id)
    ),
    -- uma leitura por raça e espécie (config da fazenda > referência da raça > padrão da espécie)
    gest AS (
        SELECT q.raca, q.especie_id, public.fn_dias_gestacao(q.raca, v_tenant, q.especie_id) AS dias
          FROM (SELECT DISTINCT COALESCE(ev.raca, '') AS raca, ev.especie_id FROM ev) q
    ),
    ev2 AS (
        SELECT ev.*, g.dias AS gest_dias
          FROM ev JOIN gest g ON g.raca = COALESCE(ev.raca, '') AND g.especie_id = ev.especie_id
    ),
    conc AS (
        SELECT ev2.*,
               row_number() OVER (PARTITION BY animal_id ORDER BY ord) AS cord,
               lead(tipo) OVER (PARTITION BY animal_id ORDER BY ord) AS prox_tipo,
               lead(data_evento) OVER (PARTITION BY animal_id ORDER BY ord) AS prox_data
          FROM ev2 WHERE tipo IS NOT NULL
    ),
    prenhas AS (
        SELECT c.*,
               x.concepcao, x.estimada,
               (CASE WHEN c.prox_tipo IS NULL THEN 'ATIVA' WHEN c.prox_tipo = 'PARTO' THEN 'PARTO' WHEN c.prox_tipo = 'ABORTO' THEN 'ABORTO'
                     WHEN c.prox_tipo = 'VAZIA' THEN 'REVERTIDA' ELSE 'RECONFIRMADA' END) AS situacao
          FROM conc c
          CROSS JOIN LATERAL (
              SELECT CASE
                       WHEN c.data_cobertura IS NOT NULL THEN c.data_cobertura
                       WHEN c.data_evento IS NOT NULL AND COALESCE(c.dias_gestacao, 0) > 0 THEN c.data_evento - c.dias_gestacao::int
                       WHEN c.data_evento IS NOT NULL THEN COALESCE(
                           (SELECT b.data_evento FROM ev b
                             WHERE b.animal_id = c.animal_id AND b.tipo_evento IN ('IATF', 'Monta')
                               AND b.data_evento IS NOT NULL AND b.data_evento <= c.data_evento AND c.data_evento - b.data_evento <= c.cobertura_max
                             ORDER BY b.ord DESC LIMIT 1), c.data_evento)
                     END AS concepcao,
                     (c.data_cobertura IS NULL AND c.data_evento IS NOT NULL AND COALESCE(c.dias_gestacao, 0) <= 0
                      AND NOT EXISTS (SELECT 1 FROM ev b
                             WHERE b.animal_id = c.animal_id AND b.tipo_evento IN ('IATF', 'Monta')
                               AND b.data_evento IS NOT NULL AND b.data_evento <= c.data_evento AND c.data_evento - b.data_evento <= c.cobertura_max)) AS estimada
          ) x
         WHERE c.tipo = 'PRENHA'
    ),
    info AS (
        SELECT p.id, p.animal_id, p.brinco, p.animal_ativo, p.situacao, p.data_evento, p.estimada,
               CASE WHEN p.prox_tipo IS NOT NULL THEN p.prox_data END AS data_desfecho,
               p.concepcao + p.gest_dias::int AS previsao,
               CASE WHEN p.concepcao IS NULL THEN 0 ELSE greatest(0, v_hoje - p.concepcao) END AS dias_gest,
               CASE WHEN p.concepcao IS NULL THEN 0 ELSE least(100, greatest(0, v_hoje - p.concepcao)::numeric / p.gest_dias * 100) END AS progresso,
               (p.situacao = 'ATIVA' AND p.concepcao IS NOT NULL AND p.concepcao + p.gest_dias::int < v_hoje) AS atrasada
          FROM prenhas p
    ),
    ativas AS (SELECT * FROM info WHERE situacao = 'ATIVA' AND animal_ativo),
    ativas_f AS (
        SELECT * FROM ativas
         WHERE (p_busca IS NULL OR btrim(p_busca) = '' OR lower(COALESCE(brinco, '')) LIKE '%' || lower(btrim(p_busca)) || '%')
           AND (NOT p_perto_parto OR (progresso > 80 AND progresso < 100))
    ),
    -- último conclusivo, última cobertura e última palpação duvidosa por matriz ATIVA
    por_animal AS (
        SELECT a.animal_id, max(a.brinco) AS brinco,
               (SELECT c.tipo FROM conc c WHERE c.animal_id = a.animal_id ORDER BY c.cord DESC LIMIT 1) AS ult_tipo,
               (SELECT c.data_evento FROM conc c WHERE c.animal_id = a.animal_id ORDER BY c.cord DESC LIMIT 1) AS ult_data,
               (SELECT b.data_evento FROM ev b WHERE b.animal_id = a.animal_id AND b.tipo_evento IN ('IATF', 'Monta') ORDER BY b.ord DESC LIMIT 1) AS cob_data,
               (SELECT b.data_evento FROM ev b WHERE b.animal_id = a.animal_id AND b.tipo_evento = 'Palpação' AND b.resultado = 'Duvidosa' ORDER BY b.ord DESC LIMIT 1) AS duv_data,
               EXISTS (SELECT 1 FROM ev b WHERE b.animal_id = a.animal_id AND b.tipo_evento = 'Palpação' AND b.resultado = 'Duvidosa') AS tem_duv,
               EXISTS (SELECT 1 FROM ev b WHERE b.animal_id = a.animal_id AND b.tipo_evento IN ('IATF', 'Monta')) AS tem_cob
          FROM ev a WHERE a.animal_ativo GROUP BY a.animal_id
    ),
    flags AS (
        SELECT pa.*,
               (pa.tem_duv AND (pa.ult_tipo IS NULL OR COALESCE(pa.ult_data::text, '') < COALESCE(pa.duv_data::text, ''))
                AND pa.duv_data IS NOT NULL) AS pede_retoque
          FROM por_animal pa
    ),
    alertas AS (
        SELECT 'PARTO_ATRASADO' AS tipo, i.animal_id, COALESCE(i.brinco, '—') AS brinco, (v_hoje - i.previsao) AS dias, i.data_evento AS data
          FROM ativas i WHERE i.previsao IS NOT NULL AND i.previsao < v_hoje
        UNION ALL
        SELECT 'PARTO_PROXIMO', i.animal_id, COALESCE(i.brinco, '—'), (i.previsao - v_hoje), i.data_evento
          FROM ativas i WHERE i.previsao IS NOT NULL AND i.previsao >= v_hoje AND i.previsao - v_hoje <= v_d_parto
        UNION ALL
        SELECT 'RETOQUE', f.animal_id, COALESCE(f.brinco, '—'), greatest(0, v_hoje - f.duv_data), f.duv_data
          FROM flags f WHERE f.pede_retoque
        UNION ALL
        SELECT 'DIAGNOSTICO_PENDENTE', f.animal_id, COALESCE(f.brinco, '—'), (v_hoje - f.cob_data), f.cob_data
          FROM flags f
         WHERE NOT f.pede_retoque AND f.cob_data IS NOT NULL
           AND (f.ult_tipo IS NULL OR COALESCE(f.ult_data::text, '') < f.cob_data::text)
           AND v_hoje - f.cob_data >= v_d_diag
        UNION ALL
        SELECT 'SEM_RECOBERTURA', f.animal_id, COALESCE(f.brinco, '—'), (v_hoje - f.ult_data), f.ult_data
          FROM flags f
         WHERE v_alertar AND f.ult_tipo IS NOT NULL AND f.ult_tipo <> 'PRENHA' AND f.ult_data IS NOT NULL
           AND NOT (f.cob_data IS NOT NULL AND f.cob_data >= f.ult_data)
           AND v_hoje - f.ult_data > CASE WHEN f.ult_tipo = 'VAZIA' THEN v_d_vazia ELSE v_d_pos END
    ),
    intervalos AS (
        SELECT (c.data_evento - lag(c.data_evento) OVER (PARTITION BY c.animal_id ORDER BY c.cord)) AS dias
          FROM conc c WHERE c.tipo = 'PARTO'
    ),
    iv AS (SELECT dias FROM intervalos WHERE dias IS NOT NULL AND dias > 0),
    expostas AS (
        SELECT b.animal_id, max(b.data_evento) AS cob
          FROM ev b
         WHERE b.animal_ativo AND b.tipo_evento IN ('IATF', 'Monta') AND b.data_evento IS NOT NULL
           AND b.data_evento <= v_hoje - 30 AND b.data_evento >= v_hoje - 365
         GROUP BY b.animal_id
    ),
    expostas_p AS (
        SELECT x.animal_id FROM expostas x
         WHERE EXISTS (SELECT 1 FROM ev b WHERE b.animal_id = x.animal_id AND b.tipo_evento = 'Palpação' AND b.resultado = 'Prenha'
                          AND b.data_evento >= x.cob)
    ),
    pagina AS (
        SELECT * FROM ativas_f
         ORDER BY previsao NULLS LAST, id
         OFFSET greatest(p_offset, 0) LIMIT greatest(least(p_limite, 200), 0)
    ),
    por_evento AS (
        SELECT * FROM info WHERE id = ANY(COALESCE(p_event_ids, '{}'::uuid[]))
    )
    SELECT jsonb_build_object(
        'hoje', v_hoje,
        'alertar_sem_recobertura', v_alertar,
        'total_eventos', (SELECT count(*) FROM ev),
        'ultimo_evento', (SELECT max(data_evento) FROM ev),
        'total_prenhas', (SELECT count(*) FROM ativas),
        'vazias', (SELECT count(*) FROM por_animal WHERE ult_tipo = 'VAZIA'),
        'partos_proximos_30d', (SELECT count(*) FROM ativas WHERE previsao IS NOT NULL AND previsao >= v_hoje AND previsao <= v_hoje + 30),
        'atrasadas', (SELECT count(*) FROM ativas WHERE atrasada),
        'intervalo_entre_partos', (SELECT CASE WHEN count(*) > 0 THEN jsonb_build_object('dias', round(avg(dias))::int, 'amostra', count(*)) END FROM iv),
        'expostas', (SELECT count(*) FROM expostas),
        'expostas_prenhas', (SELECT count(*) FROM expostas_p),
        'alertas', COALESCE((SELECT jsonb_agg(jsonb_build_object('tipo', tipo, 'animal_id', animal_id, 'brinco', brinco, 'dias', dias, 'data', data)) FROM alertas), '[]'::jsonb),
        'ativas_total', (SELECT count(*) FROM ativas_f),
        'ativas_pagina', COALESCE((SELECT jsonb_agg(jsonb_build_object(
              'id', id, 'animal_id', animal_id, 'brinco', brinco, 'previsao_parto', previsao, 'dias_gestacao', dias_gest,
              'progresso', round(progresso, 2), 'atrasada', atrasada, 'concepcao_estimada', estimada) ORDER BY previsao NULLS LAST, id) FROM pagina), '[]'::jsonb),
        'por_evento', COALESCE((SELECT jsonb_object_agg(id::text, jsonb_build_object(
              'situacao', situacao, 'data_desfecho', data_desfecho, 'previsao_parto', previsao, 'dias_gestacao', dias_gest,
              'progresso', round(progresso, 2), 'atrasada', atrasada, 'concepcao_estimada', estimada)) FROM por_evento), '{}'::jsonb),
        'por_dia', COALESCE((SELECT jsonb_agg(jsonb_build_object('d', d, 'n', n) ORDER BY d) FROM (SELECT data_evento AS d, count(*) AS n FROM ev WHERE data_evento IS NOT NULL GROUP BY data_evento) q), '[]'::jsonb)
    ) INTO v_res;

    RETURN v_res;
END;
$function$;
