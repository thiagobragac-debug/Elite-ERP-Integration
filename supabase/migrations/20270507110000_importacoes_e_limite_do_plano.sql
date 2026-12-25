-- Teste de 24/12/2026, T-02, T-10, T-12 e T-13.
-- T-02: a importação de pesagens lia o rebanho inteiro a cada linha e passava do limite de tempo com 60 linhas. Agora lê
--       uma vez, tem um modo que só confere (p_so_validar) e reconhece a pesagem que já estava gravada.
-- T-10: dois envios ao mesmo tempo passavam juntos do limite de animais do plano; agora um espera o outro.
-- T-12: animal importado com lote e sem pasto ficava sem pasto; herda o do lote quando ele pode receber animais.
-- T-13: a entrada no lote era gravada com a data da importação; agora é a da entrada do animal.
do $guarda$
begin
  if md5(pg_get_functiondef('public.rpc_importar_animais(uuid,uuid,jsonb)'::regprocedure)) <> '81fb5668e007ac718055481dbef93dd6' then
    raise exception 'rpc_importar_animais mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.rpc_importar_pesagens(uuid,uuid,jsonb)'::regprocedure)) <> '0ca4f3c028c810702706cd58dc0427d2' then
    raise exception 'rpc_importar_pesagens mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.enforce_tenant_animal_limit()'::regprocedure)) <> '2cbd0493c79f9a811b5a2a3e3348cc18' then
    raise exception 'enforce_tenant_animal_limit mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

CREATE OR REPLACE FUNCTION public.enforce_tenant_animal_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_limit INT;
    v_count INT;
    v_tol INT;
    v_plano_nome TEXT;
BEGIN
    -- Nascimento pelo parto: nunca recusa (o excedente aparece como aviso, não como erro).
    IF COALESCE(current_setting('tauze.origem_reproducao', true), '') = '1' THEN
        RETURN NEW;
    END IF;

    SELECT plano INTO v_plano_nome FROM public.tenants WHERE id = NEW.tenant_id;
    IF v_plano_nome IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT animals_limit INTO v_limit FROM public.fn_plano_limites(v_plano_nome) sp;
    v_limit := COALESCE(v_limit, 0);

    -- 0 = ilimitado (trial/demo/plano admin/sem plano cadastrado).
    IF v_limit > 0 THEN
        -- dois envios ao mesmo tempo contavam o rebanho antes de o outro gravar e passavam juntos do limite
        PERFORM pg_advisory_xact_lock(hashtext('limite_animais'), hashtext(NEW.tenant_id::text));
        v_limit := v_limit + public.fn_addon_total(NEW.tenant_id, 'animals');
        v_tol := public.fn_tolerancia_animais(NEW.tenant_id);
        -- Só o rebanho conta: vendidos, abatidos e mortos ficam no histórico sem ocupar vaga.
        v_count := public.fn_animais_no_rebanho(NEW.tenant_id);
        IF NEW.status = 'A_CHEGAR' THEN
            v_count := v_count + (SELECT count(*) FROM public.animais a
                                   WHERE a.tenant_id = NEW.tenant_id AND a.deleted_at IS NULL AND a.status = 'A_CHEGAR');
        END IF;
        IF v_count >= v_limit + v_tol THEN
            RAISE EXCEPTION 'Limite de % animais no rebanho atingido para o plano %. Contrate um add-on ou mude de plano. (Nascimentos continuam sendo registrados.)', v_limit + v_tol, v_plano_nome;
        END IF;
    END IF;

    RETURN NEW;
END;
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
                      OR NOT public.fn_categoria_calculavel(r.categoria)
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

-- assinatura nova: o modo de conferência é opcional, a chamada antiga continua valendo
drop function public.rpc_importar_pesagens(uuid,uuid,jsonb);
CREATE OR REPLACE FUNCTION public.rpc_importar_pesagens(p_tenant_id uuid, p_fazenda_id uuid, p_linhas jsonb, p_so_validar boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje  date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_n     int;
    v_erros jsonb := '[]'::jsonb;
    v_imp   int := 0;
    v_ja    int := 0;
    v_prontas jsonb;
    r       record;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_pesagem', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar pesagens.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_fazenda_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Selecione uma fazenda válida para importar as pesagens.' USING ERRCODE = 'P0001';
    END IF;
    IF p_linhas IS NULL OR jsonb_typeof(p_linhas) <> 'array' OR jsonb_array_length(p_linhas) = 0 THEN
        RAISE EXCEPTION 'Nenhuma linha para importar.' USING ERRCODE = 'P0001';
    END IF;
    v_n := jsonb_array_length(p_linhas);
    IF v_n > 1000 THEN
        RAISE EXCEPTION 'Envie no máximo 1000 linhas por chamada (recebidas: %).', v_n USING ERRCODE = 'P0001';
    END IF;

    -- Uma leitura só do rebanho da fazenda para todas as linhas. Procurar animal por animal relia o rebanho inteiro a
    -- cada linha e 60 pesagens passavam do limite de tempo.
    WITH l AS MATERIALIZED (
        SELECT x.linha, x.brinco, x.rfid, x.data_pesagem, x.peso, x.jejum,
               upper(nullif(btrim(x.brinco), '')) AS b, regexp_replace(coalesce(x.rfid, ''), '\D', '', 'g') AS chip
          FROM jsonb_to_recordset(p_linhas)
            AS x(linha int, brinco text, rfid text, data_pesagem date, peso numeric, jejum text)
    ), reb AS MATERIALIZED (
        SELECT a.id, upper(btrim(a.brinco)) AS b, regexp_replace(coalesce(a.brinco_eletronico, ''), '\D', '', 'g') AS chip,
               a.status IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO') AS vivo, a.created_at
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND a.fazenda_id = p_fazenda_id
    ), por_brinco AS (
        SELECT DISTINCT ON (reb.b) reb.b, reb.id FROM reb WHERE reb.b IN (SELECT l.b FROM l)
         ORDER BY reb.b, reb.vivo DESC, reb.created_at DESC
    ), por_chip AS (
        SELECT DISTINCT ON (reb.chip) reb.chip, reb.id FROM reb WHERE length(reb.chip) >= 15 ORDER BY reb.chip, reb.vivo DESC, reb.created_at DESC
    ), achado AS (
        SELECT l.*, CASE WHEN l.b IS NOT NULL THEN pb.id ELSE pc.id END AS animal_id
          FROM l LEFT JOIN por_brinco pb ON pb.b = l.b LEFT JOIN por_chip pc ON l.b IS NULL AND pc.chip = l.chip
    ), conferido AS (
        SELECT c.*, g.id AS gravada, g.peso AS peso_gravado,
               count(*) OVER (PARTITION BY c.animal_id, c.data_pesagem) AS vezes
          FROM achado c
          LEFT JOIN public.pesagens g ON g.tenant_id = p_tenant_id AND g.animal_id = c.animal_id
                                     AND g.data_pesagem = c.data_pesagem AND g.deleted_at IS NULL
    ), veredito AS (
        SELECT c.*,
               CASE WHEN c.animal_id IS NULL THEN 'Animal não encontrado nesta fazenda (informe brinco ou chip).'
                    WHEN c.peso IS NULL OR c.peso < 5 OR c.peso > 1500 THEN 'Peso fora da faixa aceita (5 a 1500 kg).'
                    WHEN c.data_pesagem IS NULL OR c.data_pesagem > v_hoje THEN 'Data da pesagem ausente ou no futuro.'
                    WHEN c.vezes > 1 THEN 'Este animal aparece mais de uma vez na planilha com a mesma data.'
                    WHEN c.gravada IS NOT NULL AND c.peso_gravado IS DISTINCT FROM c.peso
                    THEN 'Este animal já tem pesagem nesta data com outro peso (' || replace(trim_scale(c.peso_gravado)::text, '.', ',') || ' kg).'
               END AS erro
          FROM conferido c
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object('linha', v.linha, 'brinco', coalesce(v.brinco, v.rfid), 'erro', v.erro) ORDER BY v.linha)
                    FILTER (WHERE v.erro IS NOT NULL), '[]'::jsonb),
           coalesce(jsonb_agg(jsonb_build_object('linha', v.linha, 'brinco', coalesce(v.brinco, v.rfid), 'animal_id', v.animal_id,
                                                 'data', v.data_pesagem, 'peso', v.peso,
                                                 'jejum', upper(btrim(coalesce(v.jejum, ''))) IN ('S', 'SIM', '1', 'TRUE')) ORDER BY v.linha)
                    FILTER (WHERE v.erro IS NULL AND v.gravada IS NULL), '[]'::jsonb),
           -- a mesma pesagem já gravada: reenviar a planilha depois de uma queda não é erro
           count(*) FILTER (WHERE v.erro IS NULL AND v.gravada IS NOT NULL)
      INTO v_erros, v_prontas, v_ja
      FROM veredito v;

    IF p_so_validar THEN
        RETURN jsonb_build_object('ok', jsonb_array_length(v_erros) = 0, 'importados', 0, 'ja_existiam', v_ja, 'erros', v_erros);
    END IF;

    IF jsonb_array_length(v_erros) = 0 THEN
        FOR r IN SELECT * FROM jsonb_to_recordset(v_prontas)
              AS x(linha int, brinco text, animal_id uuid, data date, peso numeric, jejum boolean) ORDER BY x.linha
        LOOP
            BEGIN
                INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao, em_jejum, origem)
                VALUES (p_tenant_id, p_fazenda_id, r.animal_id, r.peso, r.data, 'Pesagem histórica — importação', r.jejum, 'IMPORTACAO');
                v_imp := v_imp + 1;
            EXCEPTION
                WHEN query_canceled THEN RAISE;
                WHEN OTHERS THEN
                    v_erros := v_erros || jsonb_build_object('linha', r.linha, 'brinco', r.brinco, 'erro', SQLERRM);
            END;
        END LOOP;
    END IF;

    IF jsonb_array_length(v_erros) > 0 THEN
        -- tudo ou nada em cada chamada: o erro desfaz as linhas boas gravadas até aqui
        RAISE EXCEPTION 'IMPORTACAO_PESAGENS: %', v_erros::text USING ERRCODE = 'P0001';
    END IF;
    RETURN jsonb_build_object('ok', true, 'importados', v_imp, 'ja_existiam', v_ja, 'erros', '[]'::jsonb);
END;
$function$;
revoke all on function public.rpc_importar_pesagens(uuid,uuid,jsonb,boolean) from public, anon;
grant execute on function public.rpc_importar_pesagens(uuid,uuid,jsonb,boolean) to authenticated, service_role;
