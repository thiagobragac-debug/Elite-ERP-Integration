-- LOTE 7 / V-12: gado comprado que ainda não chegou.
-- Antes ele nascia como QUARENTENA e contava no rebanho, na lotação, na evolução do mês e no limite do plano.
-- Status novo A_CHEGAR: vale da compra até "Registrar chegada" (rpc_concluir_compra_animais).
--   * o servidor decide o status pela situação da compra; o que a tela manda não vale (site antigo continua funcionando);
--   * quase todas as leituras usam lista fechada (ATIVO, QUARENTENA) e deixam o status novo de fora sozinhas;
--     aqui estão só as que negavam status ou que precisam enxergar o animal que vai chegar;
--   * brinco: o animal a chegar reserva o número (mesmo índice único);
--   * limite do plano: não conta no rebanho; a conta é feita ao registrar a compra, para a chegada nunca ser recusada.
SET LOCAL lock_timeout = '8s';

ALTER TABLE public.animais DROP CONSTRAINT IF EXISTS animais_status_check;
ALTER TABLE public.animais ADD CONSTRAINT animais_status_check CHECK (status = ANY (ARRAY[
  'ATIVO', 'QUARENTENA', 'A_CHEGAR', 'ABATIDO', 'VENDIDO', 'MORTO', 'EM_EMBARQUE', 'EM_TRANSITO',
  'TRANSFERIDO', 'EXCLUIDO', 'DESCARTADO', 'EXTRAVIADO']::text[]));

DROP INDEX IF EXISTS public.ux_animais_brinco_rebanho_vivo;
CREATE UNIQUE INDEX ux_animais_brinco_rebanho_vivo ON public.animais
  (tenant_id, COALESCE(fazenda_id, '00000000-0000-0000-0000-000000000000'::uuid), upper(btrim(brinco)))
  WHERE deleted_at IS NULL
    AND status = ANY (ARRAY['ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO', 'A_CHEGAR']::text[]);

do $guarda$
begin
  if md5(pg_get_functiondef('public.fn_animais_no_rebanho(uuid)'::regprocedure)) <> '08fb8c2dbf9e74c4735526e317fe266d' then
    raise exception 'fn_animais_no_rebanho mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.enforce_tenant_animal_limit()'::regprocedure)) <> 'e5e696b38468019642182b3a15c3b49a' then
    raise exception 'enforce_tenant_animal_limit mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.fn_brinco_ocupado(uuid,uuid,text,uuid)'::regprocedure)) <> 'c5c1f5a87c4e29e34f14d01b81ea4cc3' then
    raise exception 'fn_brinco_ocupado mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.fn_brincos_em_uso_na_fazenda(uuid,uuid[],uuid)'::regprocedure)) <> '0c933a8bc10a380d0cf5d745e6e3f3d4' then
    raise exception 'fn_brincos_em_uso_na_fazenda mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.trg_lote_com_animais_protege()'::regprocedure)) <> '39fed7ce0ee6421ac04129c82b258314' then
    raise exception 'trg_lote_com_animais_protege mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.trg_lote_com_animais_nao_troca_fazenda()'::regprocedure)) <> '9e184c845e32783e0de39096b5bf9722' then
    raise exception 'trg_lote_com_animais_nao_troca_fazenda mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.fn_compra_desfazer_efeitos(uuid,uuid)'::regprocedure)) <> '55e5619b24fd4931050d0288c6edefae' then
    raise exception 'fn_compra_desfazer_efeitos mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.fn_valida_data_pesagem()'::regprocedure)) <> 'fe84a793ae0559a2297894073fc74687' then
    raise exception 'fn_valida_data_pesagem mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.get_animal_stats(uuid,uuid)'::regprocedure)) <> '25b0033706075fbed56f697bef6aee24' then
    raise exception 'get_animal_stats mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.fn_resultado_lotes_calc(uuid,uuid[],uuid)'::regprocedure)) <> '00d194d635c3b50500dc530252de3f17' then
    raise exception 'fn_resultado_lotes_calc mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.rpc_registrar_compra_animais(uuid,jsonb,jsonb,jsonb,jsonb)'::regprocedure)) <> '939801463a510d225730261a78914ad2' then
    raise exception 'rpc_registrar_compra_animais mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.rpc_concluir_compra_animais(uuid,uuid,date,numeric,uuid,uuid[],numeric)'::regprocedure)) <> '38b59abfa2d50de260e6a16f3964373d' then
    raise exception 'rpc_concluir_compra_animais mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

-- Rebanho (e limite do plano): animal a chegar ainda não ocupa vaga.
CREATE OR REPLACE FUNCTION public.fn_animais_no_rebanho(p_tenant_id uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
    SELECT count(*)::int
      FROM public.animais a
     WHERE a.tenant_id = p_tenant_id
       AND a.deleted_at IS NULL
       AND upper(coalesce(a.status, 'ATIVO')) NOT IN
           ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO', 'EXCLUIDO', 'A_CHEGAR');
$function$;

-- Compra: soma o que já está a caminho, para o registro da chegada nunca ser recusado por limite.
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

CREATE OR REPLACE FUNCTION public.fn_brinco_ocupado(p_tenant uuid, p_fazenda uuid, p_brinco text, p_exceto uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT EXISTS (
        SELECT 1 FROM animais a
         WHERE a.tenant_id = p_tenant AND a.fazenda_id IS NOT DISTINCT FROM p_fazenda AND a.deleted_at IS NULL
           AND a.status IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO', 'A_CHEGAR')
           AND upper(btrim(a.brinco)) = upper(btrim(p_brinco)) AND a.id IS DISTINCT FROM p_exceto);
$function$;

CREATE OR REPLACE FUNCTION public.fn_brincos_em_uso_na_fazenda(p_tenant_id uuid, p_animal_ids uuid[], p_fazenda_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT string_agg(DISTINCT a.brinco, ', ')
    FROM animais a
    JOIN animais v ON v.tenant_id = p_tenant_id AND v.fazenda_id = p_fazenda_id AND v.deleted_at IS NULL
                  AND v.status IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO', 'A_CHEGAR')
                  AND upper(btrim(v.brinco)) = upper(btrim(a.brinco))
                  AND v.id <> ALL (p_animal_ids)
   WHERE a.tenant_id = p_tenant_id AND a.id = ANY (p_animal_ids);
$function$;

-- Lote esperando gado comprado não se exclui nem se finaliza.
CREATE OR REPLACE FUNCTION public.trg_lote_com_animais_protege()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_n int;
BEGIN
    IF current_user IN ('authenticated', 'anon')
       AND (TG_OP = 'DELETE'
            OR (OLD.deleted_at IS NULL AND NEW.deleted_at IS NOT NULL)
            OR (upper(COALESCE(NEW.status, '')) = 'FINALIZADO' AND upper(COALESCE(OLD.status, '')) <> 'FINALIZADO')) THEN
        SELECT count(*) INTO v_n FROM public.animais a
         WHERE a.lote_id = OLD.id AND a.deleted_at IS NULL AND upper(a.status) IN ('ATIVO', 'QUARENTENA', 'A_CHEGAR');
        IF v_n > 0 THEN
            RAISE EXCEPTION 'LOTE_COM_ANIMAIS: o lote tem % animal(is). Mova-os ou use o encerramento do lote.', v_n
                USING ERRCODE = 'P0001';
        END IF;
    END IF;
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $function$;

CREATE OR REPLACE FUNCTION public.trg_lote_com_animais_nao_troca_fazenda()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_n int;
BEGIN
  IF auth.uid() IS NULL OR NEW.fazenda_id IS NULL OR NEW.fazenda_id IS NOT DISTINCT FROM OLD.fazenda_id THEN
    RETURN NEW;
  END IF;
  SELECT count(*) INTO v_n FROM animais
   WHERE lote_id = NEW.id AND deleted_at IS NULL AND fazenda_id IS NOT NULL AND fazenda_id <> NEW.fazenda_id
     AND upper(coalesce(status, '')) IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO', 'A_CHEGAR');
  IF v_n > 0 THEN
    RAISE EXCEPTION 'O lote "%" tem % animal(is) e não pode trocar de fazenda. Transferência entre fazendas é feita pelo Romaneio (tipo Transferência), que registra GTA e transporte.', NEW.nome, v_n
      USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.fn_compra_desfazer_efeitos(p_tenant_id uuid, p_lote_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_prefixo   text := 'Compra de animais #' || upper(left(p_lote_id::text, 8));
    v_fora      int;
    v_pagas     int;
    v_contas    int;
    v_animais   int;
    v_pesagens  int := 0;
    v_ldest     uuid;
    v_lcusto    numeric;
    v_lqtd      int;
    v_lpeso     numeric;
BEGIN
    SELECT count(*) INTO v_fora
      FROM public.animais a
     WHERE a.tenant_id = p_tenant_id
       AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL
       AND upper(coalesce(a.status, '')) NOT IN ('ATIVO', 'QUARENTENA', 'A_CHEGAR');
    IF v_fora > 0 THEN
        RAISE EXCEPTION '% animal(is) desta compra já foram vendidos, abatidos, movimentados ou baixados. Não é possível desfazer a compra.', v_fora
            USING ERRCODE = 'P0001';
    END IF;

    -- Compra concluída com histórico (manejo, trato, reprodução, embarque ou pesagem depois da
    -- chegada): apagar levava meses de história junto. Nesse caso o caminho é baixar os animais.
    IF EXISTS (
        SELECT 1 FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id AND a.deleted_at IS NULL
           AND (EXISTS (SELECT 1 FROM public.sanidade_animais x WHERE x.animal_id = a.id)
             OR EXISTS (SELECT 1 FROM public.sanidade x WHERE x.animal_id = a.id AND x.deleted_at IS NULL)
             OR EXISTS (SELECT 1 FROM public.nutricao_animais x WHERE x.animal_id = a.id)
             OR EXISTS (SELECT 1 FROM public.eventos_reprodutivos x WHERE x.animal_id = a.id AND x.deleted_at IS NULL)
             OR EXISTS (SELECT 1 FROM public.romaneios_animais x WHERE x.animal_id = a.id)
             OR EXISTS (SELECT 1 FROM public.pesagens x
                         WHERE x.animal_id = a.id AND x.deleted_at IS NULL
                           AND x.observacao IS DISTINCT FROM 'Pesagem de entrada — compra'
                           AND x.observacao IS DISTINCT FROM 'Pesagem de chegada — compra'))
    ) THEN
        RAISE EXCEPTION 'Os animais desta compra já têm histórico (manejo, trato, reprodução, pesagem ou embarque). Não é possível desfazer a compra; dê baixa nos animais.'
            USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_pagas
      FROM public.contas_pagar c
     WHERE c.tenant_id = p_tenant_id
       AND (c.compra_id = p_lote_id OR (c.compra_id IS NULL AND c.descricao LIKE v_prefixo || '%'))
       AND upper(coalesce(c.status, '')) = 'PAGO';
    IF v_pagas > 0 THEN
        RAISE EXCEPTION 'Existem parcelas desta compra já pagas. Estorne o pagamento no Financeiro primeiro.'
            USING ERRCODE = 'P0001';
    END IF;

    DELETE FROM public.contas_pagar c
     WHERE c.tenant_id = p_tenant_id
       AND (c.compra_id = p_lote_id OR (c.compra_id IS NULL AND c.descricao LIKE v_prefixo || '%'));
    GET DIAGNOSTICS v_contas = ROW_COUNT;

    -- Pesagens de entrada/chegada geradas pela compra (e qualquer outra dos animais da compra)
    UPDATE public.pesagens p
       SET deleted_at = now()
     WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
       AND p.animal_id IN (SELECT a.id FROM public.animais a
                            WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id);
    GET DIAGNOSTICS v_pesagens = ROW_COUNT;

    UPDATE public.animais a
       SET deleted_at = now(), status = 'EXCLUIDO'
     WHERE a.tenant_id = p_tenant_id
       AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL;
    GET DIAGNOSTICS v_animais = ROW_COUNT;

    -- Desfaz o que a compra somou no lote destino
    SELECT c.lote_destino_id, c.lote_custo_aplicado, c.lote_qtd_aplicada, c.lote_peso_aplicado_kg
      INTO v_ldest, v_lcusto, v_lqtd, v_lpeso
      FROM public.lotes_compra c
     WHERE c.id = p_lote_id AND c.tenant_id = p_tenant_id;

    IF v_ldest IS NOT NULL AND coalesce(v_lqtd, 0) > 0 THEN
        UPDATE public.lotes l
           SET custo_total_aquisicao = CASE WHEN l.custo_total_aquisicao IS NULL THEN NULL
                                            ELSE greatest(l.custo_total_aquisicao - coalesce(v_lcusto, 0), 0) END,
               custo_por_cabeca      = CASE WHEN l.custo_total_aquisicao IS NOT NULL
                                             AND coalesce(l.quantidade_recebida, 0) - v_lqtd > 0
                                            THEN round(greatest(l.custo_total_aquisicao - coalesce(v_lcusto, 0), 0)
                                                       / (l.quantidade_recebida - v_lqtd), 2)
                                            ELSE NULL END,
               peso_entrada          = CASE WHEN coalesce(l.quantidade_recebida, 0) - v_lqtd > 0
                                             AND coalesce(l.peso_entrada, 0) > 0 AND coalesce(v_lpeso, 0) > 0
                                            THEN round(greatest(l.peso_entrada * l.quantidade_recebida - v_lpeso, 0)
                                                       / (l.quantidade_recebida - v_lqtd), 2)
                                            WHEN coalesce(l.quantidade_recebida, 0) - v_lqtd <= 0 THEN 0
                                            ELSE l.peso_entrada END,
               quantidade_recebida   = greatest(coalesce(l.quantidade_recebida, 0) - v_lqtd, 0)
         WHERE l.id = v_ldest AND l.tenant_id = p_tenant_id;

        -- Lote que voltou a ficar vazio: limpa os dados descritivos que ESTA compra gravou
        -- (só se ainda forem iguais aos da compra; nunca apaga o que foi digitado à mão).
        UPDATE public.lotes l
           SET nf_numero  = CASE WHEN l.nf_numero  IS NOT DISTINCT FROM lc.nota_fiscal THEN NULL ELSE l.nf_numero END,
               finalidade = CASE WHEN l.finalidade IS NOT DISTINCT FROM lc.finalidade  THEN NULL ELSE l.finalidade END,
               data_inicio = CASE WHEN l.data_inicio IS NOT DISTINCT FROM lc.data_compra THEN NULL ELSE l.data_inicio END,
               fornecedor = CASE WHEN l.fornecedor IS NOT DISTINCT FROM
                                      (SELECT pa.nome FROM public.parceiros pa WHERE pa.id = lc.fornecedor_id)
                                 THEN NULL ELSE l.fornecedor END
          FROM public.lotes_compra lc
         WHERE l.id = v_ldest AND l.tenant_id = p_tenant_id
           AND lc.id = p_lote_id AND lc.tenant_id = p_tenant_id
           AND coalesce(l.quantidade_recebida, 0) = 0;

        UPDATE public.lotes_compra
           SET lote_custo_aplicado = NULL, lote_qtd_aplicada = NULL, lote_peso_aplicado_kg = NULL
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    END IF;

    DELETE FROM public.notas_entrada n
     USING public.lotes_compra c
     WHERE c.id = p_lote_id AND c.tenant_id = p_tenant_id AND c.nota_entrada_propria
       AND n.id = c.nota_entrada_id AND n.tenant_id = p_tenant_id
       AND NOT EXISTS (SELECT 1 FROM public.lotes_compra o WHERE o.nota_entrada_id = n.id AND o.id <> c.id)
       AND NOT EXISTS (SELECT 1 FROM public.contas_pagar cp WHERE cp.nota_entrada_id = n.id);

    RETURN jsonb_build_object(
        'contas_removidas', v_contas,
        'animais_removidos', v_animais,
        'pesagens_removidas', v_pesagens
    );
END;
$function$;

-- Só a pesagem da própria compra (entrada ou identificação) entra antes da chegada.
CREATE OR REPLACE FUNCTION public.fn_valida_data_pesagem()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje     DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_entrada  DATE;
    v_primeira DATE;
BEGIN
    IF NEW.data_pesagem IS NULL OR NEW.deleted_at IS NOT NULL THEN
        RETURN NEW;
    END IF;

    IF TG_OP = 'UPDATE'
       AND NEW.data_pesagem IS NOT DISTINCT FROM OLD.data_pesagem
       AND NEW.animal_id IS NOT DISTINCT FROM OLD.animal_id THEN
        RETURN NEW;
    END IF;

    IF NEW.data_pesagem > v_hoje THEN
        RAISE EXCEPTION 'Data da pesagem (%) está no futuro. Informe hoje ou uma data passada.',
            to_char(NEW.data_pesagem, 'DD/MM/YYYY');
    END IF;

    IF COALESCE(NEW.observacao, '') NOT IN ('Pesagem de entrada — compra', 'Pesagem de identificação — compra')
       AND EXISTS (SELECT 1 FROM animais a WHERE a.id = NEW.animal_id AND a.status = 'A_CHEGAR') THEN
        RAISE EXCEPTION 'O animal % ainda não chegou à fazenda. Registre a chegada em Compras antes de pesar.',
            (SELECT a.brinco FROM animais a WHERE a.id = NEW.animal_id) USING ERRCODE = 'P0001';
    END IF;

    PERFORM public.fn_exige_animal_no_rebanho(NEW.animal_id, NEW.data_pesagem, 'Pesagem');

    -- Nascido na fazenda: está nela desde o nascimento, mesmo que o parto seja lançado dias depois.
    SELECT COALESCE(LEAST(a.data_entrada, lc.data_compra),
                    lc.data_compra,
                    a.data_entrada,
                    CASE WHEN a.origem = 'Nascimento na fazenda' THEN a.data_nascimento END,
                    (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) /*pct20-entrada*/
      INTO v_entrada
      FROM animais a
      LEFT JOIN lotes_compra lc ON lc.id = a.lote_compra_id
     WHERE a.id = NEW.animal_id;

    SELECT MIN(p.data_pesagem)
      INTO v_primeira
      FROM pesagens p
     WHERE p.animal_id = NEW.animal_id
       AND p.deleted_at IS NULL
       AND p.id IS DISTINCT FROM NEW.id;

    IF v_primeira IS NOT NULL AND (v_entrada IS NULL OR v_primeira < v_entrada) THEN
        v_entrada := v_primeira;
    END IF;

    IF v_entrada IS NOT NULL AND NEW.data_pesagem < v_entrada THEN
        RAISE EXCEPTION 'Data da pesagem (%) é anterior à entrada do animal na fazenda (%).',
            to_char(NEW.data_pesagem, 'DD/MM/YYYY'), to_char(v_entrada, 'DD/MM/YYYY');
    END IF;

    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_animal_stats(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT jsonb_build_object(
      'active',      COUNT(*) FILTER (WHERE status = 'ATIVO'),
      'quarantine',  COUNT(*) FILTER (WHERE status = 'QUARENTENA'),
      'arriving',    COUNT(*) FILTER (WHERE status = 'A_CHEGAR'),
      'dead',        COUNT(*) FILTER (WHERE status = 'MORTO'),
      'sold',        COUNT(*) FILTER (WHERE status = 'VENDIDO'),
      'slaughtered', COUNT(*) FILTER (WHERE status = 'ABATIDO'),
      'discarded',   COUNT(*) FILTER (WHERE status = 'DESCARTADO'),
      'lost',        COUNT(*) FILTER (WHERE status = 'EXTRAVIADO'),
      -- rebanho vivo na propriedade (inclui o que está embarcando/em trânsito)
      'total_live',  COUNT(*) FILTER (WHERE status IN ('ATIVO','QUARENTENA','EM_EMBARQUE','EM_TRANSITO')),
      'avg_weight',  COALESCE(
                       AVG(COALESCE(peso_atual, peso_inicial))
                         FILTER (WHERE status IN ('ATIVO','QUARENTENA')
                                   AND COALESCE(peso_atual, peso_inicial, 0) > 0),
                       0)
    ) INTO v_result
    FROM public.animais
    WHERE tenant_id = v_auth_tenant
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND deleted_at IS NULL;

    RETURN v_result;
END;
$function$;

-- Resultado do lote: gado a chegar entra quando chega.
CREATE OR REPLACE FUNCTION public.fn_resultado_lotes_calc(p_tenant uuid, p_lote_ids uuid[], p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS SETOF resultado_lote_calc
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
BEGIN
    -- BOV-A-02: rendimento da fazenda do lote (senão o da organização, senão 52). Entrada = rendimento - 4
    -- (DIFERENCA_RENDIMENTO_ENTRADA_PP em src/utils/zootecnia.ts).

    RETURN QUERY
    WITH base AS (
        -- Motor único: uma linha por animal (lote = COALESCE(lote_id, lote_saida_id)), com o custo por componente.
        SELECT r.animal_id, r.lote_id AS lid, r.aquisicao, r.nutricao, r.sanidade,
               r.reproducao + r.estoque + r.maquinario + r.frete + r.despesas AS outros,
               r.total, r.e_perda,
               upper(coalesce(r.status, '')) AS st,
               a.peso_inicial, a.peso_atual, a.valor_venda, a.romaneio_id,
               a.lote_id AS lote_atual, rx.acerto_em,
               public.fn_pecuaria_parametro(p_tenant, 'rendimentoCarcaca', 40, 65, 52, lt.fazenda_id) AS rc
          FROM public.custo_animais_resumo(p_tenant, NULL, NULL, p_fazenda) r
          JOIN public.animais a ON a.id = r.animal_id
          LEFT JOIN public.romaneios rx ON rx.id = a.romaneio_id
          LEFT JOIN public.lotes lt ON lt.id = r.lote_id
         WHERE r.lote_id = ANY (p_lote_ids) AND a.status IS DISTINCT FROM 'A_CHEGAR'
    ), rom AS (
        -- Carcaça real do acerto, para ratear entre os animais do romaneio pelo peso de embarque.
        SELECT ro.id AS rid, ro.peso_carcaca_kg AS carcaca,
               sum(ra.peso_embarque) FILTER (WHERE ra.peso_embarque > 0) AS peso_emb,
               count(*) AS n
          FROM public.romaneios ro
          JOIN public.romaneios_animais ra ON ra.romaneio_id = ro.id
         WHERE ro.tenant_id = p_tenant
           AND ro.id IN (SELECT romaneio_id FROM base WHERE romaneio_id IS NOT NULL)
         GROUP BY ro.id, ro.peso_carcaca_kg
    ), arr AS (
        SELECT b.lid,
               -- só animais com peso de entrada medem produção (sem ele, a @ de saída inteira viraria "produzida")
               sum(b.peso_inicial * (b.rc - 4) / 100.0 / 15.0)
                   FILTER (WHERE NOT b.e_perda AND b.peso_inicial > 0) AS a_ent,
               sum(CASE
                       WHEN b.st IN ('VENDIDO', 'ABATIDO') THEN
                           CASE WHEN COALESCE(rm.carcaca, 0) > 0
                                THEN rm.carcaca / 15.0 * CASE WHEN COALESCE(rm.peso_emb, 0) > 0 AND COALESCE(ra.peso_embarque, 0) > 0
                                                              THEN ra.peso_embarque / rm.peso_emb
                                                              ELSE 1.0 / NULLIF(rm.n, 0) END
                                ELSE COALESCE(NULLIF(ra.peso_embarque, 0), NULLIF(b.peso_atual, 0), b.peso_inicial, 0) * b.rc / 100.0 / 15.0
                           END
                       ELSE COALESCE(NULLIF(b.peso_atual, 0), b.peso_inicial, 0) * b.rc / 100.0 / 15.0
                   END) FILTER (WHERE NOT b.e_perda AND b.peso_inicial > 0) AS a_sai,
               sum(CASE
                       WHEN COALESCE(rm.carcaca, 0) > 0
                            THEN rm.carcaca / 15.0 * CASE WHEN COALESCE(rm.peso_emb, 0) > 0 AND COALESCE(ra.peso_embarque, 0) > 0
                                                          THEN ra.peso_embarque / rm.peso_emb
                                                          ELSE 1.0 / NULLIF(rm.n, 0) END
                       ELSE COALESCE(NULLIF(ra.peso_embarque, 0), NULLIF(b.peso_atual, 0), b.peso_inicial, 0) * b.rc / 100.0 / 15.0
                   END) FILTER (WHERE b.st IN ('VENDIDO', 'ABATIDO')) AS a_vend
          FROM base b
          LEFT JOIN public.romaneios_animais ra ON ra.animal_id = b.animal_id AND ra.romaneio_id = b.romaneio_id
          LEFT JOIN rom rm ON rm.rid = b.romaneio_id
         GROUP BY b.lid
    ), est AS (
        SELECT e.lote_id AS lid, sum(GREATEST(e.fim - e.ini, 0))::numeric AS dias
          FROM public.vw_frota_estadias_lote e
         WHERE e.tenant_id = p_tenant AND e.lote_id = ANY (p_lote_ids)
         GROUP BY e.lote_id
    ), soma AS (
        SELECT b.lid,
               max(b.rc) AS rc,
               count(*)::int AS entraram,
               count(*) FILTER (WHERE b.lote_atual = b.lid AND b.st IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO'))::int AS atuais,
               count(*) FILTER (WHERE b.st IN ('VENDIDO', 'ABATIDO'))::int AS vendidas,
               count(*) FILTER (WHERE b.e_perda)::int AS perdas,
               sum(b.aquisicao) AS aq, sum(b.nutricao) AS nu, sum(b.sanidade) AS sa, sum(b.outros) AS ou,
               sum(b.total) AS tot,
               sum(b.total) FILTER (WHERE b.e_perda) AS perd,
               sum(b.total) FILTER (WHERE b.st IN ('VENDIDO', 'ABATIDO') AND NOT b.e_perda) AS vend,
               sum(b.valor_venda) FILTER (WHERE b.st IN ('VENDIDO', 'ABATIDO')) AS rec,
               bool_or(b.st IN ('VENDIDO', 'ABATIDO') AND b.acerto_em IS NULL) AS rec_est,
               sum(b.total - b.aquisicao) AS prod_all,
               sum(b.total - b.aquisicao) FILTER (WHERE NOT b.e_perda AND b.peso_inicial > 0) AS prod_ok
          FROM base b
         GROUP BY b.lid
    )
    SELECT s.lid, s.entraram, s.atuais, s.vendidas, s.perdas,
           round(COALESCE(s.aq, 0), 2), round(COALESCE(s.nu, 0), 2), round(COALESCE(s.sa, 0), 2), round(COALESCE(s.ou, 0), 2),
           round(COALESCE(s.tot, 0), 2), round(COALESCE(s.perd, 0), 2), round(COALESCE(s.vend, 0), 2),
           round(COALESCE(s.rec, 0), 2), COALESCE(s.rec_est, false),
           round(COALESCE(ar.a_ent, 0), 3), round(COALESCE(ar.a_sai, 0), 3), round(COALESCE(ar.a_vend, 0), 3),
           round(COALESCE(ar.a_sai, 0) - COALESCE(ar.a_ent, 0), 3),
           -- numerador do custo da @ produzida: custo sem a aquisição. Com perdas: o custo dos que morreram também entra.
           round(COALESCE(s.prod_all, 0), 2),
           round(COALESCE(s.prod_ok, 0), 2),
           COALESCE(es.dias, 0),
           s.rc
      FROM soma s
      LEFT JOIN arr ar ON ar.lid = s.lid
      LEFT JOIN est es ON es.lid = s.lid;
END
$function$;

CREATE OR REPLACE FUNCTION public.rpc_registrar_compra_animais(p_tenant_id uuid, p_lote jsonb, p_animais jsonb, p_nota jsonb DEFAULT NULL::jsonb, p_contas jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_nota_propria boolean := false; v_nchave text; v_ndesc numeric; v_nbruto numeric; v_ntipo text; v_devido numeric; v_soma numeric; v_soma_an numeric; v_n_vc int;
    v_lote_id     uuid;
    v_nota_id     uuid := NULL;
    v_qtd         int;
    v_nf          text;
    v_forn        uuid;
    v_n_animais   int;
    v_n_contas    int := 0;
    v_n_pes       int := 0;
    v_hoje        date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data_compra date;
    v_data_pes    date;
    v_data_ent    date;
    v_created     timestamptz;
    v_n_sem_lote  int;
    v_n_lotes     int;
    v_lote_dest   uuid := NULL;
    v_lt          public.lotes%ROWTYPE;
    v_vagas       jsonb;
    v_custo       numeric;
    v_forn_nome   text;
    v_n_exist     int;
    v_qtd_antes   int;
    v_kg_antes    numeric;
    v_n_peso      int;
    v_kg_novo     numeric;
    v_qtd_rec     int;
    v_custo_tot   numeric;
    v_nf_lote     text;
    v_forn_lote   text;
    -- PCT-25c (COM-18 item 5): retenção configurável de Funrural/SENAR
    v_cfg         record;
    v_pf          record;
    v_ret_aplica  boolean := false;
    v_ret_base    numeric := 0;
    v_ret_inss    numeric := 0;
    v_ret_senar   numeric := 0;
    v_ret_total   numeric := 0;
    v_ret_motivo  text;
    v_vend_total  numeric := 0;
    v_vend_ult    bigint;
    v_novas       jsonb := '[]'::jsonb;
    v_elem        jsonb;
    v_ord         bigint;
    v_novo        numeric;
    v_acum        numeric := 0;
    v_venc_ret    date;
    v_fazenda_ret uuid;
    -- PCT-18 (CPA-02): como o preço foi fechado e de que peso
    v_forma       text;
    v_base_peso   text;
    v_quebra_comb numeric;
    v_morte_conta text;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar compras de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_lote IS NULL OR jsonb_typeof(p_lote) <> 'object' THEN
        RAISE EXCEPTION 'Dados da compra ausentes.';
    END IF;
    IF p_animais IS NULL OR jsonb_typeof(p_animais) <> 'array' OR jsonb_array_length(p_animais) = 0 THEN
        RAISE EXCEPTION 'Informe os animais da compra.';
    END IF;
    IF p_contas IS NULL THEN
        p_contas := '[]'::jsonb;
    END IF;
    IF jsonb_typeof(p_contas) <> 'array' THEN
        RAISE EXCEPTION 'Contas a pagar em formato inválido.';
    END IF;

    v_lote_id     := coalesce(nullif(p_lote->>'id', '')::uuid, gen_random_uuid());
    v_qtd         := (p_lote->>'quantidade_cabecas')::int;
    v_nf          := nullif(btrim(p_lote->>'nota_fiscal'), '');
    v_forn        := nullif(p_lote->>'fornecedor_id', '')::uuid;
    v_data_compra := nullif(p_lote->>'data_compra', '')::date;
    v_data_pes    := nullif(p_lote->>'data_pesagem', '')::date;

    IF v_qtd IS NULL OR v_qtd < 1 THEN
        RAISE EXCEPTION 'Quantidade de cabeças inválida.';
    END IF;
    IF jsonb_array_length(p_animais) <> v_qtd THEN
        RAISE EXCEPTION 'A compra informa % cabeças, mas % animais foram enviados.', v_qtd, jsonb_array_length(p_animais);
    END IF;
    IF v_data_compra IS NULL THEN
        RAISE EXCEPTION 'Informe a data da compra.';
    END IF;
    IF v_data_compra > v_hoje THEN
        RAISE EXCEPTION 'A data da compra não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    IF v_data_pes IS NOT NULL AND v_data_pes > v_hoje THEN
        RAISE EXCEPTION 'A data da pesagem não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;

    -- Data da pesagem de entrada = data da pesagem da compra (senão a data da compra).
    -- A trigger fn_valida_data_pesagem (20261208110000) toma como ENTRADA do animal a
    -- data_compra do lote de compra: a pesagem não pode ser anterior a ela.
    -- animais.created_at também é a data da compra (a entrada nunca fica depois da pesagem).
    v_data_ent := coalesce(v_data_pes, v_data_compra);
    IF v_data_ent < v_data_compra THEN
        RAISE EXCEPTION 'A data da pesagem (%) não pode ser anterior à data da compra (%).',
            to_char(v_data_ent, 'DD/MM/YYYY'), to_char(v_data_compra, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;
    v_created  := (v_data_compra::timestamp AT TIME ZONE 'America/Sao_Paulo');

    -- Sexo obrigatório (antes: lote fechado gravava NULL)
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_animais) AS a(sexo text)
                WHERE a.sexo IS NULL OR upper(btrim(a.sexo)) NOT IN ('M', 'F')) THEN
        RAISE EXCEPTION 'Informe o sexo (macho ou fêmea) de todos os animais da compra.' USING ERRCODE = 'P0001';
    END IF;

    -- Peso individual na mesma faixa do CHECK de pesagens
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_animais) AS a(peso_inicial numeric)
                WHERE a.peso_inicial IS NOT NULL AND (a.peso_inicial < 5 OR a.peso_inicial > 1500)) THEN
        RAISE EXCEPTION 'Peso individual fora da faixa aceita (5 a 1500 kg).' USING ERRCODE = 'P0001';
    END IF;

    -- Lote destino: um só para todos os animais; do tenant; ATIVO/PENDENTE
    SELECT count(*) FILTER (WHERE a.lote_id IS NULL),
           count(DISTINCT a.lote_id),
           (array_agg(DISTINCT a.lote_id) FILTER (WHERE a.lote_id IS NOT NULL))[1]
      INTO v_n_sem_lote, v_n_lotes, v_lote_dest
      FROM jsonb_to_recordset(p_animais) AS a(lote_id uuid);
    IF v_n_lotes > 1 OR (v_n_lotes = 1 AND v_n_sem_lote > 0) THEN
        RAISE EXCEPTION 'Todos os animais da compra devem ir para o mesmo lote de destino.' USING ERRCODE = 'P0001';
    END IF;
    IF v_lote_dest IS NOT NULL THEN
        SELECT l.* INTO v_lt
          FROM public.lotes l
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id AND l.deleted_at IS NULL
         FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Lote de destino não encontrado.' USING ERRCODE = 'P0001';
        END IF;
        IF upper(coalesce(v_lt.status, 'ATIVO')) NOT IN ('ATIVO', 'PENDENTE') THEN
            RAISE EXCEPTION 'O lote de destino está % e não recebe animais. Escolha um lote Ativo ou Pendente.',
                upper(v_lt.status) USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- Limite do plano (o trigger só conta linha a linha; aqui conferimos a compra inteira)
    v_vagas := public.fn_animais_vagas(p_tenant_id);
    IF v_vagas ? 'vagas' AND (v_vagas->>'vagas')::int < v_qtd THEN
        RAISE EXCEPTION 'Limite de % animais do plano seria ultrapassado: restam % vaga(s) e a compra tem % cabeças.',
            v_vagas->>'limite', v_vagas->>'vagas', v_qtd USING ERRCODE = 'P0001';
    END IF;

    -- NF duplicada para o mesmo fornecedor (corrida entre dois cliques/usuários)
    IF v_nf IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM public.lotes_compra l
                    WHERE l.tenant_id = p_tenant_id AND l.fornecedor_id IS NOT DISTINCT FROM v_forn
                      AND l.nota_fiscal = v_nf) THEN
            RAISE EXCEPTION 'Já existe uma compra com a NF % para este fornecedor.', v_nf USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- PCT-18 (CPA-02): forma de negociação, base do peso e quem arca com a morte no transporte.
    v_forma       := upper(coalesce(nullif(btrim(p_lote->>'forma_negociacao'), ''), 'TOTAL'));
    v_base_peso   := upper(coalesce(nullif(btrim(p_lote->>'base_peso'), ''), 'ORIGEM'));
    v_morte_conta := upper(coalesce(nullif(btrim(p_lote->>'morte_por_conta'), ''), 'COMPRADOR'));
    v_quebra_comb := nullif(p_lote->>'quebra_combinada_pct', '')::numeric;
    IF v_forma NOT IN ('ARROBA', 'KG', 'CABECA', 'TOTAL') THEN
        RAISE EXCEPTION 'Forma de negociação inválida.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso NOT IN ('ORIGEM', 'DESTINO', 'ORIGEM_COM_QUEBRA') THEN
        RAISE EXCEPTION 'Base do peso inválida (origem, destino ou origem com quebra).' USING ERRCODE = 'P0001';
    END IF;
    IF v_morte_conta NOT IN ('COMPRADOR', 'VENDEDOR') THEN
        RAISE EXCEPTION 'Informe se a morte no transporte é por conta do comprador ou do vendedor.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso <> 'ORIGEM' AND v_forma NOT IN ('ARROBA', 'KG') THEN
        RAISE EXCEPTION 'Acertar pelo peso de chegada ou com quebra combinada só vale para negociação por @ ou por kg.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso = 'ORIGEM_COM_QUEBRA' THEN
        IF v_quebra_comb IS NULL OR v_quebra_comb <= 0 OR v_quebra_comb > 15 THEN
            RAISE EXCEPTION 'Informe a quebra combinada (maior que 0 e até 15%%).' USING ERRCODE = 'P0001';
        END IF;
        IF coalesce(nullif(p_lote->>'peso_total_kg', '')::numeric, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso de origem para acertar com quebra combinada.' USING ERRCODE = 'P0001';
        END IF;
    ELSE
        v_quebra_comb := NULL;
    END IF;

    -- Nota de entrada (opcional)
    IF p_nota IS NOT NULL AND jsonb_typeof(p_nota) = 'object' THEN
        IF nullif(p_nota->>'nota_existente_id', '') IS NOT NULL THEN
            -- "NF já lançada": vincula a nota escolhida, que precisa ser deste fornecedor
            SELECT n.id INTO v_nota_id FROM public.notas_entrada n
             WHERE n.id = (p_nota->>'nota_existente_id')::uuid AND n.tenant_id = p_tenant_id
               AND n.fornecedor_id IS NOT DISTINCT FROM nullif(p_lote->>'fornecedor_id', '')::uuid;
            IF v_nota_id IS NULL THEN
                RAISE EXCEPTION 'A nota de entrada escolhida não existe ou não é deste fornecedor.' USING ERRCODE = 'P0001';
            END IF;
        ELSE
            IF EXISTS (SELECT 1 FROM public.notas_entrada n
                        WHERE n.tenant_id = p_tenant_id
                          AND n.fornecedor_id IS NOT DISTINCT FROM nullif(p_nota->>'fornecedor_id', '')::uuid
                          AND n.numero_nota = p_nota->>'numero_nota') THEN
                RAISE EXCEPTION 'A NF % deste fornecedor já foi lançada em Notas de Entrada.', p_nota->>'numero_nota'
                    USING ERRCODE = 'P0001';
            END IF;
            v_ntipo := upper(nullif(btrim(p_nota->>'tipo_documento'), ''));
            IF v_ntipo IS NOT NULL AND v_ntipo NOT IN ('NFE', 'NOTA_PRODUTOR', 'SEM_NOTA') THEN
                RAISE EXCEPTION 'Tipo de documento inválido.' USING ERRCODE = 'P0001';
            END IF;
            v_nchave := nullif(regexp_replace(coalesce(p_nota->>'chave_acesso', ''), '[^0-9]', '', 'g'), '');
            IF v_nchave IS NOT NULL AND NOT public.fn_chave_nfe_valida(v_nchave) THEN
                RAISE EXCEPTION 'A chave de acesso da NF-e é inválida (44 dígitos com dígito verificador correto).' USING ERRCODE = 'P0001';
            END IF;
            v_nbruto := coalesce(nullif(p_nota->>'valor_total', '')::numeric, nullif(p_lote->>'valor_total', '')::numeric, 0);
            v_ndesc := least(greatest(coalesce(nullif(p_lote->>'valor_desconto', '')::numeric, 0), 0), v_nbruto);
            INSERT INTO public.notas_entrada
                (tenant_id, fazenda_id, fornecedor_id, numero_nota, serie, data_emissao, data_entrada,
                 valor_liquido, valor_total, desconto, observacoes, tipo_documento, chave_xml, modelo_fiscal)
            SELECT p_tenant_id, r.fazenda_id, r.fornecedor_id, r.numero_nota, nullif(btrim(r.serie), ''), r.data_emissao,
                   coalesce(r.data_entrada, r.data_emissao), v_nbruto - v_ndesc, v_nbruto, v_ndesc, r.observacoes,
                   v_ntipo, v_nchave, CASE WHEN v_ntipo = 'NFE' THEN '55' END
              FROM jsonb_to_record(p_nota) AS r(
                    fazenda_id uuid, fornecedor_id uuid, numero_nota text, serie text, data_emissao date,
                    data_entrada date, observacoes text)
            RETURNING id INTO v_nota_id;
            v_nota_propria := true;
            INSERT INTO public.notas_entrada_itens
                (tenant_id, nota_id, descricao, quantidade, unidade, embalagem_fator, quantidade_estoque,
                 preco_unitario, desconto, valor_total, custo_unitario_estoque, is_storable)
            VALUES (p_tenant_id, v_nota_id,
                    'Bovinos - ' || v_qtd || ' cab.' || coalesce(' ' || nullif(btrim(p_lote->>'categoria_predominante'), ''), ''),
                    v_qtd, 'CAB', 1, v_qtd, round(v_nbruto / v_qtd, 4), v_ndesc, v_nbruto - v_ndesc,
                    round((v_nbruto - v_ndesc) / v_qtd, 4), false);
        END IF;
    END IF;

    -- Lote de compra
    INSERT INTO public.lotes_compra
        (id, tenant_id, fazenda_id, fornecedor_id, data_compra, data_chegada, data_pesagem,
         nota_fiscal, gta_numero, gta_serie, gta_emissao, gta_validade, municipio_origem, uf_origem,
         nome_corretor, comissao_corretor, observacoes, quantidade_cabecas, valor_total,
         valor_desconto, peso_total_kg, peso_medio_kg, preco_arroba, total_arrobas,
         fazenda_destino_id, raca_predominante, categoria_predominante, finalidade,
         transportadora, motorista, placa_veiculo, valor_frete, frete_por_conta,
         exige_quarentena, dias_quarentena, status, integracao_financeira, forma_pagamento,
         valor_entrada, num_parcelas, intervalo_parcelas_dias, data_primeiro_vencimento,
         nota_entrada_id, forma_negociacao, preco_negociado, base_peso, quebra_combinada_pct,
         morte_por_conta, valor_original)
    SELECT v_lote_id, p_tenant_id, r.fazenda_id, r.fornecedor_id, r.data_compra, r.data_chegada, r.data_pesagem,
           v_nf, r.gta_numero, r.gta_serie, r.gta_emissao, r.gta_validade, r.municipio_origem, r.uf_origem,
           r.nome_corretor, coalesce(r.comissao_corretor, 0), r.observacoes, v_qtd, coalesce(r.valor_total, 0),
           coalesce(r.valor_desconto, 0), r.peso_total_kg, r.peso_medio_kg, r.preco_arroba, r.total_arrobas,
           r.fazenda_destino_id, r.raca_predominante, r.categoria_predominante, r.finalidade,
           r.transportadora, r.motorista, r.placa_veiculo, r.valor_frete, coalesce(r.frete_por_conta, 'CIF'),
           coalesce(r.exige_quarentena, false), coalesce(r.dias_quarentena, 14), coalesce(r.status, 'PENDENTE'),
           coalesce(r.integracao_financeira, 'new'), coalesce(r.forma_pagamento, 'prazo'),
           r.valor_entrada, coalesce(r.num_parcelas, 1), coalesce(r.intervalo_parcelas_dias, 30),
           r.data_primeiro_vencimento, v_nota_id,
           v_forma, r.preco_negociado, v_base_peso, v_quebra_comb, v_morte_conta, coalesce(r.valor_total, 0)
      FROM jsonb_to_record(p_lote) AS r(
            fazenda_id uuid, fornecedor_id uuid, data_compra date, data_chegada date, data_pesagem date,
            gta_numero text, gta_serie text, gta_emissao date, gta_validade date, municipio_origem text,
            uf_origem text, nome_corretor text, comissao_corretor numeric, observacoes text,
            valor_total numeric, valor_desconto numeric, peso_total_kg numeric, peso_medio_kg numeric,
            preco_arroba numeric, total_arrobas numeric, fazenda_destino_id uuid, raca_predominante text,
            categoria_predominante text, finalidade text, transportadora text, motorista text,
            placa_veiculo text, valor_frete numeric, frete_por_conta text, exige_quarentena boolean,
            dias_quarentena int, status text, integracao_financeira text, forma_pagamento text,
            valor_entrada numeric, num_parcelas int, intervalo_parcelas_dias int,
            data_primeiro_vencimento date, preco_negociado numeric);

    -- Animais (brinco repetido no rebanho estoura o índice único e desfaz tudo)
    INSERT INTO public.animais
        (tenant_id, lote_compra_id, fazenda_id, lote_id, raca, categoria, finalidade, valor_compra,
         origem, status, brinco, brinco_eletronico, sexo, peso_inicial, peso_atual, created_at,
         data_nascimento, data_nascimento_estimada, castrado)
    SELECT p_tenant_id, v_lote_id, a.fazenda_id, a.lote_id, a.raca, a.categoria, a.finalidade, a.valor_compra,
           coalesce(a.origem, 'COMPRA'), 
           -- V-12: quem decide é a situação da compra, não a tela
           CASE WHEN upper(coalesce(nullif(btrim(p_lote->>'status'), ''), 'PENDENTE')) IN ('PENDENTE', 'EM_TRANSITO')
                THEN 'A_CHEGAR' ELSE coalesce(a.status, 'ATIVO') END,
           btrim(a.brinco), a.brinco_eletronico,
           upper(btrim(a.sexo)), a.peso_inicial, a.peso_atual, v_created,
           -- nascimento estimado pela idade média informada na compra (nunca depois da compra)
           CASE WHEN a.data_nascimento IS NOT NULL
                 AND a.data_nascimento <= coalesce(v_data_compra, (now() AT TIME ZONE 'America/Sao_Paulo')::date)
                THEN a.data_nascimento END,
           coalesce(a.data_nascimento IS NOT NULL AND a.data_nascimento_estimada, false),
           coalesce(a.castrado, false) AND upper(btrim(a.sexo)) = 'M' /*lote1-castrado*/
      FROM jsonb_to_recordset(p_animais) AS a(
            brinco text, brinco_eletronico text, sexo text, peso_inicial numeric, peso_atual numeric,
            fazenda_id uuid, lote_id uuid, raca text, categoria text, finalidade text,
            valor_compra numeric, status text, origem text,
            data_nascimento date, data_nascimento_estimada boolean, castrado boolean);
    GET DIAGNOSTICS v_n_animais = ROW_COUNT;

    -- Pesagem de entrada: uma por animal com peso (dá base ao GMD). Instrução separada da
    -- dos animais para os triggers de pesagens enxergarem as linhas já gravadas.
    INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
    SELECT p_tenant_id, an.fazenda_id, an.id, an.peso_inicial, v_data_ent, 'Pesagem de entrada — compra'
      FROM public.animais an
     WHERE an.tenant_id = p_tenant_id AND an.lote_compra_id = v_lote_id
       AND an.deleted_at IS NULL AND an.peso_inicial IS NOT NULL AND an.peso_inicial > 0;
    GET DIAGNOSTICS v_n_pes = ROW_COUNT;

    -- Lote destino: soma custo, quantidade e peso de entrada
    IF v_lote_dest IS NOT NULL THEN
        SELECT greatest(0, coalesce(c.valor_total, 0) - coalesce(c.valor_desconto, 0))
               + CASE WHEN c.frete_por_conta = 'FOB' THEN coalesce(c.valor_frete, 0) ELSE 0 END
               + coalesce(c.comissao_corretor, 0)
          INTO v_custo
          FROM public.lotes_compra c WHERE c.id = v_lote_id;

        SELECT count(*) INTO v_n_exist
          FROM public.animais an
         WHERE an.lote_id = v_lote_dest AND an.tenant_id = p_tenant_id AND an.deleted_at IS NULL
           AND an.lote_compra_id IS DISTINCT FROM v_lote_id
           AND upper(coalesce(an.status, '')) NOT IN
               ('ABATIDO','MORTO','VENDIDO','EXCLUIDO','TRANSFERIDO','DESCARTADO','EXTRAVIADO');

        SELECT count(*) FILTER (WHERE an.peso_inicial > 0),
               coalesce(sum(an.peso_inicial) FILTER (WHERE an.peso_inicial > 0), 0)
          INTO v_n_peso, v_kg_novo
          FROM public.animais an
         WHERE an.tenant_id = p_tenant_id AND an.lote_compra_id = v_lote_id AND an.deleted_at IS NULL;

        v_qtd_antes := greatest(coalesce(v_lt.quantidade_recebida, 0), v_n_exist);
        v_kg_antes  := coalesce(v_lt.peso_entrada, 0) * v_qtd_antes;
        v_qtd_rec   := coalesce(v_lt.quantidade_recebida, 0) + v_n_animais;
        v_custo_tot := coalesce(v_lt.custo_total_aquisicao, 0) + coalesce(v_custo, 0);

        SELECT p.nome INTO v_forn_nome FROM public.parceiros p WHERE p.id = v_forn;
        v_nf_lote   := v_nf;
        v_forn_lote := v_forn_nome;

        UPDATE public.lotes l
           SET custo_total_aquisicao = v_custo_tot,
               quantidade_recebida   = v_qtd_rec,
               custo_por_cabeca      = round(v_custo_tot / nullif(v_qtd_rec, 0), 2),
               peso_entrada          = CASE
                                         WHEN v_n_peso > 0 AND (v_qtd_antes + v_n_peso) > 0
                                           THEN round((v_kg_antes + v_kg_novo) / (v_qtd_antes + v_n_peso), 2)
                                         ELSE l.peso_entrada
                                       END,
               data_inicio           = coalesce(l.data_inicio,
                                                nullif(p_lote->>'data_chegada', '')::date, v_data_compra),
               finalidade            = CASE WHEN nullif(btrim(l.finalidade), '') IS NULL
                                            THEN nullif(btrim(p_lote->>'finalidade'), '')
                                            ELSE l.finalidade END,
               nf_numero             = CASE
                                         WHEN v_nf_lote IS NULL THEN l.nf_numero
                                         WHEN nullif(btrim(l.nf_numero), '') IS NULL THEN v_nf_lote
                                         WHEN position(v_nf_lote IN l.nf_numero) > 0 THEN l.nf_numero
                                         ELSE l.nf_numero || ', ' || v_nf_lote
                                       END,
               fornecedor            = CASE
                                         WHEN v_forn_lote IS NULL THEN l.fornecedor
                                         WHEN nullif(btrim(l.fornecedor), '') IS NULL THEN v_forn_lote
                                         WHEN position(v_forn_lote IN l.fornecedor) > 0 THEN l.fornecedor
                                         ELSE l.fornecedor || ' / ' || v_forn_lote
                                       END
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id;

        UPDATE public.lotes_compra
           SET lote_destino_id       = v_lote_dest,
               lote_custo_aplicado   = coalesce(v_custo, 0),
               lote_qtd_aplicada     = v_n_animais,
               lote_peso_aplicado_kg = v_kg_novo
         WHERE id = v_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- PCT-25c (COM-18 item 5): Funrural/SENAR retido do produtor rural PF. Só retém quando a empresa liga a opção em
    -- Configuração fiscal, é pessoa jurídica (adquirente sub-rogado) e o fornecedor é produtor rural PF que não
    -- foi marcado como "não retém". A base é o valor da compra menos o desconto (o que se deve ao vendedor).
    -- O usuário pode zerar a retenção desta compra informando o motivo. O servidor calcula; o valor enviado pela
    -- tela não é usado. A retenção sai das parcelas do vendedor e vira dois títulos a recolher.
    IF jsonb_array_length(p_contas) > 0 AND v_forn IS NOT NULL THEN
        SELECT c.funrural_animais_retem AS retem, c.funrural_animais_aliq_inss AS inss,
               c.funrural_animais_aliq_senar AS senar, c.funrural_animais_dia_venc AS dia, c.tipo_pessoa
          INTO v_cfg
          FROM public.tenant_config_fiscal c WHERE c.tenant_id = p_tenant_id;
        IF FOUND AND coalesce(v_cfg.retem, false) AND coalesce(v_cfg.tipo_pessoa, '') = 'PJ' THEN
            SELECT p.produtor_rural, p.tipo_pessoa, p.funrural_retem INTO v_pf
              FROM public.parceiros p WHERE p.id = v_forn AND p.tenant_id = p_tenant_id;
            IF coalesce(v_pf.produtor_rural, false) AND coalesce(v_pf.tipo_pessoa, '') = 'PF'
               AND v_pf.funrural_retem IS DISTINCT FROM false THEN
                v_ret_aplica := true;
            END IF;
        END IF;
        IF v_ret_aplica AND coalesce((p_lote->>'funrural_zerar')::boolean, false) THEN
            v_ret_motivo := btrim(coalesce(p_lote->>'funrural_motivo', ''));
            IF length(v_ret_motivo) < 5 THEN
                RAISE EXCEPTION 'FUNRURAL_MOTIVO: informe o motivo (mínimo 5 letras) para não reter o Funrural nesta compra.' USING ERRCODE = 'P0001';
            END IF;
            v_ret_aplica := false;
        ELSE
            v_ret_motivo := NULL;
        END IF;
        IF v_ret_aplica THEN
            v_ret_base := greatest(coalesce(nullif(p_lote->>'valor_total', '')::numeric, 0)
                                   - coalesce(nullif(p_lote->>'valor_desconto', '')::numeric, 0), 0);
            v_ret_inss := round(v_ret_base * v_cfg.inss / 100, 2);
            v_ret_senar := round(v_ret_base * v_cfg.senar / 100, 2);
            v_ret_total := v_ret_inss + v_ret_senar;
            IF v_ret_total > 0 THEN
                SELECT coalesce(sum(c.valor_total), 0), max(t.o) INTO v_vend_total, v_vend_ult
                  FROM jsonb_array_elements(p_contas) WITH ORDINALITY AS t(e, o),
                       LATERAL jsonb_to_record(t.e) AS c(fornecedor_id uuid, valor_total numeric, parcela_num int)
                 WHERE c.fornecedor_id = v_forn AND c.parcela_num IS NOT NULL;
                IF v_vend_total <= v_ret_total THEN
                    RAISE EXCEPTION 'FUNRURAL_VALOR: a retenção (R$ %) não cabe nas parcelas do vendedor (R$ %). Zere a retenção desta compra informando o motivo.',
                        v_ret_total, v_vend_total USING ERRCODE = 'P0001';
                END IF;
                FOR v_elem, v_ord IN SELECT t.e, t.o FROM jsonb_array_elements(p_contas) WITH ORDINALITY AS t(e, o) LOOP
                    IF nullif(v_elem->>'fornecedor_id', '')::uuid IS NOT DISTINCT FROM v_forn
                       AND nullif(v_elem->>'parcela_num', '') IS NOT NULL THEN
                        IF v_ord = v_vend_ult THEN
                            v_novo := (v_vend_total - v_ret_total) - v_acum;
                        ELSE
                            v_novo := round((v_elem->>'valor_total')::numeric * (v_vend_total - v_ret_total) / v_vend_total, 2);
                            v_acum := v_acum + v_novo;
                        END IF;
                        IF v_novo <= 0 THEN
                            RAISE EXCEPTION 'FUNRURAL_VALOR: a retenção deixaria uma parcela do vendedor sem valor. Zere a retenção desta compra informando o motivo.' USING ERRCODE = 'P0001';
                        END IF;
                        v_elem := jsonb_set(v_elem, '{valor_total}', to_jsonb(v_novo));
                    END IF;
                    v_novas := v_novas || jsonb_build_array(v_elem);
                END LOOP;
                p_contas := v_novas;
            END IF;
        END IF;
        UPDATE public.lotes_compra
           SET funrural_retido = v_ret_total, funrural_motivo_zerado = v_ret_motivo
         WHERE id = v_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- Contas a pagar (parcelas do vendedor + frete FOB), já vinculadas à compra
    -- CPA-04: o servidor confere o que o navegador calculou (parcelas e custo por animal).
    IF jsonb_array_length(p_contas) > 0 AND lower(coalesce(p_lote->>'forma_pagamento', '')) <> 'troca' THEN
        v_devido := greatest(coalesce(nullif(p_lote->>'valor_total', '')::numeric, 0)
                             - coalesce(nullif(p_lote->>'valor_desconto', '')::numeric, 0), 0)
                    + CASE WHEN upper(coalesce(p_lote->>'frete_por_conta', '')) = 'FOB'
                           THEN coalesce(nullif(p_lote->>'valor_frete', '')::numeric, 0) ELSE 0 END
                    + coalesce(nullif(p_lote->>'comissao_corretor', '')::numeric, 0);
        SELECT coalesce(sum(c.valor_total), 0) + coalesce(v_ret_total, 0) INTO v_soma
          FROM jsonb_to_recordset(p_contas) AS c(valor_total numeric);
        IF abs(v_soma - v_devido) > 0.05 THEN
            RAISE EXCEPTION 'As parcelas (R$ %) não fecham com o valor da compra (R$ %).', round(v_soma, 2), round(v_devido, 2)
                USING ERRCODE = 'P0001';
        END IF;
        SELECT coalesce(sum(a.valor_compra), 0), count(*) FILTER (WHERE a.valor_compra IS NOT NULL) INTO v_soma_an, v_n_vc
          FROM jsonb_to_recordset(p_animais) AS a(valor_compra numeric);
        IF v_n_vc = v_qtd AND abs(v_soma_an - v_devido) > 0.05 * v_qtd THEN
            RAISE EXCEPTION 'O custo por animal (soma R$ %) não fecha com o custo da compra (R$ %).', round(v_soma_an, 2), round(v_devido, 2)
                USING ERRCODE = 'P0001';
        END IF;
    END IF;
    IF jsonb_array_length(p_contas) > 0 THEN
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_contas) AS c(valor_total numeric, data_vencimento date)
                    WHERE c.valor_total IS NULL OR c.valor_total <= 0 OR c.data_vencimento IS NULL) THEN
            RAISE EXCEPTION 'Conta a pagar com valor ou vencimento inválido.';
        END IF;
        -- PCT-15 (INT-07/VIVO-03): o título nasce com o lote de destino, a data de emissão (= data da compra), o
        -- documento (NF), o centro de custo e, nas parcelas do vendedor, o número da parcela e o grupo (= a compra).
        INSERT INTO public.contas_pagar
            (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, compra_id,
             categoria_id, lote_id, data_emissao, documento, centro_custo, parcela_num, parcela_total, grupo_parcelas)
        SELECT p_tenant_id, c.fazenda_id, c.fornecedor_id, c.descricao, c.valor_total, c.data_vencimento,
               'PENDENTE', v_lote_id,
               -- parcelas do vendedor, frete e comissão são custo de aquisição do gado
               public.fn_categoria_financeira(p_tenant_id, 'Compra de Animais', '#0ea5e9'),
               v_lote_dest, v_data_compra, v_nf, 'bovinocultura',
               c.parcela_num, c.parcela_total,
               CASE WHEN c.parcela_total IS NOT NULL THEN v_lote_id END
          FROM jsonb_to_recordset(p_contas) AS c(
                fazenda_id uuid, fornecedor_id uuid, descricao text, valor_total numeric, data_vencimento date,
                parcela_num int, parcela_total int);
        GET DIAGNOSTICS v_n_contas = ROW_COUNT;

        -- PCT-25c: títulos da retenção (obrigação do comprador com a Receita), no dia configurado do mês seguinte
        IF v_ret_total > 0 THEN
            v_fazenda_ret := nullif(p_lote->>'fazenda_id', '')::uuid;
            v_venc_ret := (date_trunc('month', v_data_compra) + interval '1 month'
                           + make_interval(days => least(greatest(coalesce(v_cfg.dia, 20), 1), 28) - 1))::date;
            INSERT INTO public.contas_pagar
                (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, compra_id,
                 categoria_id, lote_id, data_emissao, documento, centro_custo)
            SELECT p_tenant_id, v_fazenda_ret, NULL, t.descricao, t.valor, v_venc_ret, 'PENDENTE', v_lote_id,
                   public.fn_categoria_financeira(p_tenant_id, 'Funrural e SENAR'),
                   v_lote_dest, v_data_compra, v_nf, 'bovinocultura'
              FROM (VALUES
                      ('Funrural INSS/RAT retido - compra de gado' || coalesce(' NF ' || v_nf, '') || ' (recolher à Receita)', v_ret_inss),
                      ('SENAR retido - compra de gado' || coalesce(' NF ' || v_nf, '') || ' (recolher)', v_ret_senar)
                   ) AS t(descricao, valor)
             WHERE t.valor > 0;
        END IF;
    END IF;

    UPDATE public.lotes_compra SET nota_entrada_propria = v_nota_propria
     WHERE id = v_lote_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object(
        'lote_id', v_lote_id,
        'nota_entrada_id', v_nota_id,
        'animais', v_n_animais,
        'pesagens', v_n_pes,
        'contas', v_n_contas,
        'funrural_retido', v_ret_total,
        'lote_destino_atualizado', v_lote_dest IS NOT NULL
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_concluir_compra_animais(p_tenant_id uuid, p_lote_id uuid, p_data_chegada date DEFAULT NULL::date, p_peso_chegada_kg numeric DEFAULT NULL::numeric, p_pasto_id uuid DEFAULT NULL::uuid, p_mortos uuid[] DEFAULT NULL::uuid[], p_valor_final numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje        date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_status      text;
    v_exige       boolean;
    v_prev        date;
    v_data_compra date;
    v_peso_compra numeric;
    v_chegada     date;
    v_liberados   int := 0;
    v_n           int;
    v_base        numeric;
    v_quebra_pct  numeric := NULL;
    v_n_pes       int := 0;
    v_fator       numeric;
    -- mortes no transporte
    v_mortos      uuid[] := '{}';
    v_n_mortos    int := 0;
    v_ok          int;
    v_total       int;
    v_custo_total numeric;
    v_vivos       int;
    -- pasto
    v_pasto_faz   uuid;
    v_no_pasto    int := 0;
    -- PCT-18 (CPA-02): acerto pelo peso de chegada / morte por conta do vendedor
    v_forma       text;
    v_preco_neg   numeric;
    v_preco_arr   numeric;
    v_preco_kg    numeric;
    v_base_peso   text;
    v_quebra_comb numeric;
    v_morte_conta text;
    v_val_ant     numeric;
    v_val_orig    numeric;
    v_desc        numeric;
    v_qtd_lote    int;
    v_peso_orig   numeric;
    v_forn        uuid;
    v_frete       numeric;
    v_frete_por   text;
    v_comissao    numeric;
    v_lote_dest   uuid;
    v_custo_apl   numeric;
    v_ret_ant     numeric;
    v_ret_novo    numeric;
    v_cheio       numeric;
    v_val_novo    numeric := NULL;
    v_recalc      boolean := false;
    v_vivos_fim   int;
    v_alvo        numeric;
    v_pago_np     numeric;
    v_baixado     numeric;
    v_aberto_tot  numeric;
    v_aberto_novo numeric;
    v_custo_novo  numeric;
    v_acum        numeric;
    v_novo        numeric;
    v_ult         uuid;
    -- PCT-25d: a nota de entrada gerada na compra acompanha o valor acertado
    v_nota_id     uuid;
    v_dif_nota    numeric;
    r             record;

BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar a chegada de compras.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT l.status, coalesce(l.exige_quarentena, false), l.data_chegada, l.data_compra, l.peso_total_kg
      INTO v_status, v_exige, v_prev, v_data_compra, v_peso_compra
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Compra não encontrada.';
    END IF;
    IF upper(coalesce(v_status, '')) NOT IN ('PENDENTE', 'EM_TRANSITO') THEN
        RAISE EXCEPTION 'Só é possível registrar a chegada de compras Pendentes ou Em Trânsito (status atual: %).', v_status
            USING ERRCODE = 'P0001';
    END IF;

    -- A data informada na chegada prevalece sobre a "previsão" gravada na compra.
    v_chegada := coalesce(p_data_chegada, v_prev, v_hoje);
    IF v_chegada > v_hoje THEN
        RAISE EXCEPTION 'A data de chegada não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    IF v_data_compra IS NOT NULL AND v_chegada < v_data_compra THEN
        RAISE EXCEPTION 'A chegada não pode ser anterior à data da compra (%).',
            to_char(v_data_compra, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;

    -- V-12: a partir daqui o gado está na fazenda. Passa por QUARENTENA e, se a compra não exige
    -- quarentena, vira ATIVO mais abaixo (o fluxo que já existia).
    UPDATE public.animais a
       SET status = 'QUARENTENA'
     WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL AND a.status = 'A_CHEGAR';

    -- ── Mortes no transporte ────────────────────────────────────────────────
    SELECT coalesce(array_agg(DISTINCT x), '{}') INTO v_mortos
      FROM unnest(coalesce(p_mortos, '{}'::uuid[])) AS x
     WHERE x IS NOT NULL;
    v_n_mortos := coalesce(array_length(v_mortos, 1), 0);

    IF v_n_mortos > 0 THEN
        SELECT count(*) INTO v_ok
          FROM public.animais a
         WHERE a.id = ANY (v_mortos) AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
        IF v_ok <> v_n_mortos THEN
            RAISE EXCEPTION 'Há animal informado como morto que não pertence a esta compra (ou já foi baixado).'
                USING ERRCODE = 'P0001';
        END IF;

        SELECT count(*), coalesce(sum(coalesce(a.valor_compra, 0)), 0)
          INTO v_total, v_custo_total
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

        PERFORM public.rpc_baixar_animal(p_tenant_id, v_mortos, 'MORTE', v_chegada,
                                         'Morte no transporte da compra', 'Transporte');

        -- O que foi pago pelo lote é absorvido por quem chegou vivo.
        v_vivos := v_total - v_n_mortos;
        IF v_vivos > 0 AND v_custo_total > 0 THEN
            UPDATE public.animais a
               SET valor_compra = round(v_custo_total / v_vivos, 2)
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
            UPDATE public.animais a
               SET valor_compra = 0
             WHERE a.id = ANY (v_mortos) AND a.tenant_id = p_tenant_id;
        END IF;
    END IF;

    -- ── Peso de chegada (opcional): quebra de transporte + pesagem de chegada por animal ──
    IF p_peso_chegada_kg IS NOT NULL THEN
        IF p_peso_chegada_kg <= 0 THEN
            RAISE EXCEPTION 'O peso de chegada deve ser maior que zero.' USING ERRCODE = 'P0001';
        END IF;

        SELECT count(*), coalesce(sum(coalesce(a.peso_inicial, a.peso_atual, 0)), 0)
          INTO v_n, v_base
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

        IF v_n > 0 THEN
            IF p_peso_chegada_kg / v_n < 5 OR p_peso_chegada_kg / v_n > 1500 THEN
                RAISE EXCEPTION 'Peso de chegada incompatível com % animais (média de % kg).',
                    v_n, round(p_peso_chegada_kg / v_n, 1) USING ERRCODE = 'P0001';
            END IF;

            -- Base da quebra: peso da balança da compra; sem ele (ou com mortes, quando o peso
            -- da compra inclui quem não chegou), a soma dos pesos de entrada dos vivos.
            IF coalesce(v_peso_compra, 0) > 0 AND v_n_mortos = 0 THEN
                v_quebra_pct := round((v_peso_compra - p_peso_chegada_kg) / v_peso_compra * 100, 2);
            ELSIF v_base > 0 THEN
                v_quebra_pct := round((v_base - p_peso_chegada_kg) / v_base * 100, 2);
            END IF;

            v_fator := CASE WHEN v_base > 0 THEN p_peso_chegada_kg / v_base ELSE NULL END;

            -- Peso rateado pela proporção de cada animal na entrada (sem base: média igual).
            -- Mesmo dia da pesagem de entrada: atualiza a pesagem existente.
            INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
            SELECT p_tenant_id, a.fazenda_id, a.id,
                   least(1500, greatest(5, round(
                       CASE WHEN v_fator IS NOT NULL
                            THEN coalesce(a.peso_inicial, a.peso_atual, 0) * v_fator
                            ELSE p_peso_chegada_kg / v_n END, 1))),
                   v_chegada, 'Pesagem de chegada — compra'
              FROM public.animais a
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
            ON CONFLICT (tenant_id, animal_id, data_pesagem) WHERE deleted_at IS NULL
            DO UPDATE SET peso = EXCLUDED.peso, observacao = EXCLUDED.observacao;
            GET DIAGNOSTICS v_n_pes = ROW_COUNT;

            -- O peso de ENTRADA na fazenda é o de chegada: o desempenho (ganho, GMD) passa a ser
            -- medido a partir dele. O peso da balança do vendedor fica guardado em peso_origem_kg.
            UPDATE public.animais a
               SET peso_origem_kg = coalesce(a.peso_origem_kg, a.peso_inicial),
                   peso_inicial   = p.peso
              FROM public.pesagens p
             WHERE p.animal_id = a.id AND p.tenant_id = p_tenant_id
               AND p.data_pesagem = v_chegada AND p.deleted_at IS NULL
               AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

            -- A "pesagem de entrada" gerada na compra (balança do vendedor, outra data) sai do
            -- histórico: junto com a de chegada ela virava perda de peso e derrubava o GMD.
            UPDATE public.pesagens p
               SET deleted_at = now()
              FROM public.animais a
             WHERE p.animal_id = a.id AND p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
               AND p.observacao = 'Pesagem de entrada — compra'
               AND p.data_pesagem < v_chegada
               AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id;
        END IF;
    END IF;

    -- ── Pasto de destino (opcional) ─────────────────────────────────────────
    IF p_pasto_id IS NOT NULL THEN
        SELECT pa.fazenda_id INTO v_pasto_faz
          FROM public.pastos pa
         WHERE pa.id = p_pasto_id AND pa.tenant_id = p_tenant_id AND pa.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Pasto de destino não encontrado.' USING ERRCODE = 'P0001';
        END IF;
        IF EXISTS (SELECT 1 FROM public.animais a
                    WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
                      AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
                      AND a.fazenda_id IS DISTINCT FROM v_pasto_faz) THEN
            RAISE EXCEPTION 'O pasto escolhido é de outra fazenda: os animais desta compra entram na fazenda de destino.'
                USING ERRCODE = 'P0001';
        END IF;

        INSERT INTO public.pasto_movimentacoes
            (tenant_id, fazenda_id, animal_id, pasto_origem_id, pasto_destino_id, data_entrada, motivo, user_id)
        SELECT p_tenant_id, a.fazenda_id, a.id, a.pasto_id, p_pasto_id, v_chegada, 'Chegada de compra', auth.uid()
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
           AND a.pasto_id IS DISTINCT FROM p_pasto_id;

        -- O gatilho de animais recusa pasto em reforma/carência com a mensagem própria.
        UPDATE public.animais a
           SET pasto_id = p_pasto_id
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
           AND a.pasto_id IS DISTINCT FROM p_pasto_id;
        GET DIAGNOSTICS v_no_pasto = ROW_COUNT;
    END IF;

    IF NOT v_exige THEN
        UPDATE public.animais a
           SET status = 'ATIVO'
         WHERE a.tenant_id = p_tenant_id
           AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL
           AND a.status = 'QUARENTENA';
        GET DIAGNOSTICS v_liberados = ROW_COUNT;
    END IF;

    -- ── PCT-18 (CPA-02): a quantidade recebida do lote de destino desconta os mortos ──
    SELECT l.forma_negociacao, l.preco_negociado, l.preco_arroba, l.base_peso, l.quebra_combinada_pct,
           l.morte_por_conta, coalesce(l.valor_total, 0), coalesce(l.valor_original, l.valor_total, 0),
           coalesce(l.valor_desconto, 0), coalesce(l.quantidade_cabecas, 0), coalesce(l.peso_total_kg, 0),
           l.fornecedor_id, coalesce(l.valor_frete, 0), l.frete_por_conta, coalesce(l.comissao_corretor, 0),
           l.lote_destino_id, coalesce(l.lote_custo_aplicado, 0), coalesce(l.funrural_retido, 0)
      INTO v_forma, v_preco_neg, v_preco_arr, v_base_peso, v_quebra_comb, v_morte_conta, v_val_ant, v_val_orig,
           v_desc, v_qtd_lote, v_peso_orig, v_forn, v_frete, v_frete_por, v_comissao, v_lote_dest, v_custo_apl, v_ret_ant
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id;
    v_base_peso   := coalesce(v_base_peso, 'ORIGEM');
    v_morte_conta := coalesce(v_morte_conta, 'COMPRADOR');

    SELECT count(*) INTO v_vivos_fim
      FROM public.animais a
     WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

    IF v_n_mortos > 0 AND v_lote_dest IS NOT NULL THEN
        UPDATE public.lotes l
           SET quantidade_recebida = greatest(coalesce(l.quantidade_recebida, 0) - v_n_mortos, 0),
               custo_por_cabeca    = round(coalesce(l.custo_total_aquisicao, 0)
                                           / nullif(greatest(coalesce(l.quantidade_recebida, 0) - v_n_mortos, 0), 0), 2)
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id;
        UPDATE public.lotes_compra
           SET lote_qtd_aplicada = greatest(coalesce(lote_qtd_aplicada, 0) - v_n_mortos, 0)
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- ── PCT-18 (CPA-02): acerto do valor pela base de peso combinada e/ou morte por conta do vendedor ──
    IF v_base_peso = 'DESTINO' AND p_peso_chegada_kg IS NULL THEN
        RAISE EXCEPTION 'ACERTO_PESO: esta compra foi fechada pelo peso de chegada. Informe o peso total dos animais que chegaram.'
            USING ERRCODE = 'P0001';
    END IF;
    IF p_valor_final IS NOT NULL AND p_valor_final <= 0 THEN
        RAISE EXCEPTION 'O valor final da compra deve ser maior que zero.' USING ERRCODE = 'P0001';
    END IF;

    IF v_base_peso <> 'ORIGEM' OR (v_morte_conta = 'VENDEDOR' AND v_n_mortos > 0) OR p_valor_final IS NOT NULL THEN
        v_preco_kg := CASE v_forma
                        WHEN 'KG'     THEN coalesce(v_preco_neg, v_preco_arr / 30)
                        WHEN 'ARROBA' THEN coalesce(v_preco_neg, v_preco_arr) / 30
                      END;
        IF p_valor_final IS NOT NULL THEN
            v_val_novo := round(p_valor_final, 2);
        ELSE
            IF v_base_peso = 'DESTINO' THEN
                IF v_vivos_fim <= 0 OR coalesce(v_preco_kg, 0) <= 0 THEN
                    RAISE EXCEPTION 'ACERTO_PESO: sem animais vivos ou sem preço combinado para recalcular o valor da compra.'
                        USING ERRCODE = 'P0001';
                END IF;
                -- o peso de chegada é só dos vivos: a média por cabeça vale para o lote todo; se a morte
                -- for do vendedor, o valor volta a cobrir só os vivos (abaixo).
                v_cheio := v_preco_kg * (p_peso_chegada_kg / v_vivos_fim) * v_qtd_lote;
            ELSIF v_base_peso = 'ORIGEM_COM_QUEBRA' THEN
                IF coalesce(v_preco_kg, 0) <= 0 THEN
                    RAISE EXCEPTION 'ACERTO_PESO: falta o preço combinado para recalcular o valor da compra.' USING ERRCODE = 'P0001';
                END IF;
                v_cheio := v_preco_kg * v_peso_orig * (1 - coalesce(v_quebra_comb, 0) / 100);
            ELSE
                v_cheio := v_val_orig;
            END IF;
            IF v_morte_conta = 'VENDEDOR' AND v_n_mortos > 0 AND v_qtd_lote > 0 THEN
                v_val_novo := round(v_cheio * v_vivos_fim / v_qtd_lote, 2);
            ELSE
                v_val_novo := round(v_cheio, 2);
            END IF;
        END IF;
        IF v_val_novo <= 0 THEN
            RAISE EXCEPTION 'ACERTO_PESO: o valor recalculado da compra ficou zerado. Confira o peso e o preço.' USING ERRCODE = 'P0001';
        END IF;
        v_recalc := abs(v_val_novo - v_val_ant) >= 0.01;
    END IF;

    IF v_recalc THEN
        -- retenção de Funrural acompanha o valor (mesma proporção sobre valor − desconto)
        v_ret_novo := CASE WHEN v_ret_ant > 0 AND (v_val_ant - v_desc) > 0
                           THEN round(v_ret_ant * (v_val_novo - v_desc) / (v_val_ant - v_desc), 2) ELSE 0 END;
        v_alvo := (v_val_novo - v_desc) - v_ret_novo;
        IF v_alvo <= 0 THEN
            RAISE EXCEPTION 'ACERTO_VALOR: o desconto e a retenção deixam o valor ao vendedor zerado. Confira o valor final.' USING ERRCODE = 'P0001';
        END IF;

        -- parcelas do vendedor: só as abertas são reescritas; o que já foi pago/baixado fica
        SELECT coalesce(sum(c.valor_total) FILTER (WHERE c.status <> 'PENDENTE'), 0),
               coalesce(sum(coalesce(c.valor_baixado, 0)) FILTER (WHERE c.status = 'PENDENTE'), 0),
               coalesce(sum(c.valor_total - coalesce(c.valor_baixado, 0)) FILTER (WHERE c.status = 'PENDENTE'), 0)
          INTO v_pago_np, v_baixado, v_aberto_tot
          FROM public.contas_pagar c
         WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id
           AND c.fornecedor_id IS NOT DISTINCT FROM v_forn AND c.parcela_num IS NOT NULL;
        v_aberto_novo := v_alvo - v_pago_np - v_baixado;
        IF v_aberto_tot > 0 THEN
            IF v_aberto_novo <= 0 THEN
                RAISE EXCEPTION 'ACERTO_VALOR: o novo valor ao vendedor (R$ %) é menor que o já pago (R$ %). Estorne o pagamento no Financeiro antes de registrar a chegada.',
                    v_alvo, v_pago_np + v_baixado USING ERRCODE = 'P0001';
            END IF;
            v_acum := 0;
            SELECT c.id INTO v_ult FROM public.contas_pagar c
             WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.status = 'PENDENTE'
               AND c.fornecedor_id IS NOT DISTINCT FROM v_forn AND c.parcela_num IS NOT NULL
             ORDER BY c.data_vencimento DESC, c.parcela_num DESC NULLS LAST, c.id DESC LIMIT 1;
            FOR r IN SELECT c.id, c.valor_total, coalesce(c.valor_baixado, 0) AS baix, c.valor_original
                       FROM public.contas_pagar c
                      WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.status = 'PENDENTE'
                        AND c.fornecedor_id IS NOT DISTINCT FROM v_forn AND c.parcela_num IS NOT NULL
                      ORDER BY c.data_vencimento, c.parcela_num, c.id
            LOOP
                IF r.id = v_ult THEN
                    v_novo := r.baix + (v_aberto_novo - v_acum);
                ELSE
                    v_novo := r.baix + round((r.valor_total - r.baix) * v_aberto_novo / v_aberto_tot, 2);
                    v_acum := v_acum + (v_novo - r.baix);
                END IF;
                IF v_novo <= 0 THEN
                    RAISE EXCEPTION 'ACERTO_VALOR: uma parcela do vendedor ficaria sem valor. Confira o valor final.' USING ERRCODE = 'P0001';
                END IF;
                UPDATE public.contas_pagar
                   SET valor_total    = v_novo,
                       valor_original = CASE WHEN valor_original IS NOT DISTINCT FROM r.valor_total THEN v_novo ELSE valor_original END
                 WHERE id = r.id;
            END LOOP;
        ELSIF abs(v_alvo - v_pago_np) > 0.01 THEN
            RAISE EXCEPTION 'ACERTO_VALOR: as parcelas do vendedor já foram pagas. Estorne o pagamento no Financeiro antes de registrar a chegada com acerto.'
                USING ERRCODE = 'P0001';
        END IF;

        -- títulos de Funrural/SENAR retidos acompanham a nova retenção
        IF v_ret_ant > 0 THEN
            IF EXISTS (SELECT 1 FROM public.contas_pagar c
                        WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.fornecedor_id IS NULL
                          AND (c.descricao LIKE 'Funrural INSS/RAT retido - compra de gado%' OR c.descricao LIKE 'SENAR retido - compra de gado%')
                          AND c.status <> 'PENDENTE') THEN
                RAISE EXCEPTION 'ACERTO_VALOR: o Funrural desta compra já foi recolhido. Estorne o recolhimento antes de registrar a chegada com acerto.'
                    USING ERRCODE = 'P0001';
            END IF;
            v_acum := 0;
            FOR r IN SELECT c.id, c.valor_total, row_number() OVER (ORDER BY c.valor_total DESC, c.id) AS rn
                       FROM public.contas_pagar c
                      WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.fornecedor_id IS NULL
                        AND (c.descricao LIKE 'Funrural INSS/RAT retido - compra de gado%' OR c.descricao LIKE 'SENAR retido - compra de gado%')
                      ORDER BY c.valor_total DESC, c.id
            LOOP
                v_novo := round(r.valor_total * v_ret_novo / v_ret_ant, 2);
                v_acum := v_acum + v_novo;
                UPDATE public.contas_pagar SET valor_total = v_novo,
                       valor_original = CASE WHEN valor_original IS NOT DISTINCT FROM r.valor_total THEN v_novo ELSE valor_original END
                 WHERE id = r.id;
            END LOOP;
            -- centavos de arredondamento ficam no maior título
            IF v_acum <> v_ret_novo THEN
                UPDATE public.contas_pagar SET valor_total = valor_total + (v_ret_novo - v_acum)
                 WHERE id = (SELECT c.id FROM public.contas_pagar c
                              WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.fornecedor_id IS NULL
                                AND (c.descricao LIKE 'Funrural INSS/RAT retido - compra de gado%' OR c.descricao LIKE 'SENAR retido - compra de gado%')
                              ORDER BY c.valor_total DESC, c.id LIMIT 1);
            END IF;
        END IF;

        -- custo de aquisição: os que chegaram vivos absorvem o novo total (mortos ficam com zero)
        v_custo_novo := greatest(0, v_val_novo - v_desc)
                        + CASE WHEN v_frete_por = 'FOB' THEN v_frete ELSE 0 END + v_comissao;
        IF v_vivos_fim > 0 THEN
            UPDATE public.animais a
               SET valor_compra = round(v_custo_novo / v_vivos_fim, 2)
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
        END IF;
        IF v_lote_dest IS NOT NULL THEN
            UPDATE public.lotes l
               SET custo_total_aquisicao = greatest(coalesce(l.custo_total_aquisicao, 0) - v_custo_apl + v_custo_novo, 0),
                   custo_por_cabeca      = round(greatest(coalesce(l.custo_total_aquisicao, 0) - v_custo_apl + v_custo_novo, 0)
                                                 / nullif(l.quantidade_recebida, 0), 2)
             WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id;
        END IF;

        -- PCT-25d: a nota de entrada gerada na compra acompanha o novo valor (mesma diferenca no bruto e no liquido)
        SELECT l.nota_entrada_id INTO v_nota_id FROM public.lotes_compra l WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id;
        v_dif_nota := v_val_novo - v_val_ant;
        IF v_nota_id IS NOT NULL AND v_dif_nota <> 0 THEN
            UPDATE public.notas_entrada n
               SET valor_total   = n.valor_total + v_dif_nota,
                   valor_liquido = n.valor_liquido + v_dif_nota,
                   observacoes   = btrim(coalesce(n.observacoes, '') || E' \n' || 'Valor acertado na chegada (' || to_char(v_chegada, 'DD/MM/YYYY') || '): de R$ '
                                         || to_char(v_val_ant, 'FM999999990.00') || ' para R$ ' || to_char(v_val_novo, 'FM999999990.00') || '.', E' \n')
             WHERE n.id = v_nota_id AND n.tenant_id = p_tenant_id;
        END IF;

        UPDATE public.lotes_compra
           SET valor_total              = v_val_novo,
               valor_original           = coalesce(valor_original, v_val_ant),
               funrural_retido          = v_ret_novo,
               lote_custo_aplicado      = CASE WHEN v_lote_dest IS NOT NULL THEN v_custo_novo ELSE lote_custo_aplicado END,
               acerto_chegada_em        = now(),
               acerto_chegada_diferenca = v_val_novo - v_val_ant
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    END IF;

    UPDATE public.lotes_compra
       SET status                = 'CONCLUIDO',
           data_chegada          = v_chegada,
           peso_chegada_kg       = coalesce(p_peso_chegada_kg, peso_chegada_kg),
           quebra_transporte_pct = coalesce(v_quebra_pct, quebra_transporte_pct),
           pasto_destino_id      = coalesce(p_pasto_id, pasto_destino_id),
           mortos_transporte     = CASE WHEN v_n_mortos > 0 THEN v_n_mortos ELSE mortos_transporte END
     WHERE id = p_lote_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object(
        'animais_liberados', v_liberados,
        'mantidos_em_quarentena', v_exige,
        'peso_chegada_kg', p_peso_chegada_kg,
        'quebra_transporte_pct', v_quebra_pct,
        'pesagens', v_n_pes,
        'mortos', v_n_mortos,
        'no_pasto', v_no_pasto,
        'valor_anterior', v_val_ant,
        'valor_final', CASE WHEN v_recalc THEN v_val_novo ELSE v_val_ant END,
        'valor_recalculado', v_recalc
    );
END;
$function$;

-- Presença no lote (rateio de máquina e insumo): quem não chegou não consome.
CREATE OR REPLACE VIEW public.vw_frota_estadias_lote WITH (security_invoker = true) AS
WITH ev_in AS (
         SELECT h.animal_id,
            h.lote_destino_id AS lote_id,
            ((h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo'::text))::date AS ini
           FROM historico_movimentacao_animal h
          WHERE (h.lote_destino_id IS NOT NULL)
        ), ev_out AS (
         SELECT h.animal_id,
            h.lote_origem_id AS lote_id,
            ((h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo'::text))::date AS d
           FROM historico_movimentacao_animal h
          WHERE (h.lote_origem_id IS NOT NULL)
        )
 SELECT a.tenant_id,
    a.id AS animal_id,
    e.lote_id,
    e.ini,
    COALESCE(( SELECT min(o.d) AS min
           FROM ev_out o
          WHERE ((o.animal_id = e.animal_id) AND (o.lote_id = e.lote_id) AND (o.d >= e.ini))),
        CASE
            WHEN (a.lote_id = e.lote_id) THEN COALESCE(a.baixa_data, (timezone('America/Sao_Paulo'::text, now()))::date)
            ELSE COALESCE(a.baixa_data, e.ini)
        END) AS fim
   FROM (ev_in e
     JOIN animais a ON ((a.id = e.animal_id)))
  WHERE (a.deleted_at IS NULL)
UNION ALL
 SELECT a.tenant_id,
    a.id AS animal_id,
    o.lote_id,
    ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date AS ini,
    o.d AS fim
   FROM (ev_out o
     JOIN animais a ON ((a.id = o.animal_id)))
  WHERE ((a.deleted_at IS NULL) AND (NOT (EXISTS ( SELECT 1
           FROM ev_in e
          WHERE ((e.animal_id = o.animal_id) AND (e.lote_id = o.lote_id) AND (e.ini <= o.d))))))
UNION ALL
 SELECT a.tenant_id,
    a.id AS animal_id,
    a.lote_id,
    ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date AS ini,
    COALESCE(a.baixa_data, (timezone('America/Sao_Paulo'::text, now()))::date) AS fim
   FROM animais a
  WHERE ((a.deleted_at IS NULL) AND (a.lote_id IS NOT NULL) AND (a.status IS DISTINCT FROM 'A_CHEGAR'::text) AND (NOT (EXISTS ( SELECT 1
           FROM ev_in e
          WHERE ((e.animal_id = a.id) AND (e.lote_id = a.lote_id))))));

-- Despesa rateada pelo rebanho: idem.
CREATE OR REPLACE VIEW public.vw_custo_despesa_animal WITH (security_invoker = true) AS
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
            (((g_1.mes + '1 mon'::interval) - '1 day'::interval))::date AS mes_fim
           FROM g g_1
        ), par AS MATERIALIZED (
         SELECT t.tenant_id,
            (fn_pecuaria_parametro(t.tenant_id, 'diasDesmama'::text, (90)::numeric, (365)::numeric, (205)::numeric))::integer AS desmama,
            (fn_pecuaria_parametro(t.tenant_id, 'rateioDespesasUA'::text, (0)::numeric, (1)::numeric, (0)::numeric) >= (1)::numeric) AS por_ua
           FROM ( SELECT DISTINCT g_1.tenant_id
                   FROM g g_1) t
        ), bicho AS MATERIALIZED (
         SELECT a.id,
            a.tenant_id,
            a.fazenda_id,
            ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date AS ini,
            COALESCE(a.baixa_data,
                CASE
                    WHEN (upper(COALESCE(a.status, ''::text)) = ANY (ARRAY['VENDIDO'::text, 'ABATIDO'::text, 'MORTO'::text, 'DESCARTADO'::text, 'EXTRAVIADO'::text])) THEN ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date
                    ELSE (timezone('America/Sao_Paulo'::text, now()))::date
                END) AS fim,
                CASE
                    WHEN ((lower((COALESCE(a.origem, ''::character varying))::text) = ANY (ARRAY['nascido'::text, 'nascimento'::text, 'nascimento na fazenda'::text])) AND ((a.data_desmama IS NOT NULL) OR (a.data_nascimento IS NOT NULL))) THEN COALESCE(a.data_desmama, (a.data_nascimento + par.desmama))
                    ELSE NULL::date
                END AS desde,
                CASE
                    WHEN par.por_ua THEN (COALESCE(NULLIF(a.peso_atual, (0)::numeric), NULLIF(a.peso_inicial, (0)::numeric), (450)::numeric) / 450.0)
                    ELSE (1)::numeric
                END AS ua
           FROM (par
             JOIN animais a ON (((a.tenant_id = par.tenant_id) AND (a.deleted_at IS NULL) AND (a.status IS DISTINCT FROM 'A_CHEGAR'::text))))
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
           FROM ((alvo x
             JOIN vw_frota_estadias_lote es ON (((es.tenant_id = x.tenant_id) AND (es.lote_id = x.lote_id) AND (es.ini <= x.mes_fim) AND (es.fim >= x.mes))))
             JOIN bicho b ON ((b.id = es.animal_id)))
          WHERE (x.lote_id IS NOT NULL)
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
           FROM (alvo x
             JOIN bicho b ON (((b.tenant_id = x.tenant_id) AND ((x.fazenda_id IS NULL) OR (b.fazenda_id = x.fazenda_id)) AND (b.ini <= x.mes_fim) AND (b.fim >= x.mes))))
          WHERE (x.lote_id IS NULL)
        ), dias AS (
         SELECT p.tenant_id,
            p.mes,
            p.lote_id,
            p.fazenda_id,
            p.animal_id,
            ((sum(((LEAST(p.fim, p.mes_fim) - GREATEST(p.ini, p.mes, p.desde)) + 1)))::numeric * max(p.ua)) AS peso,
            max(LEAST(p.fim, p.mes_fim)) AS ate
           FROM pres p
          WHERE (LEAST(p.fim, p.mes_fim) >= GREATEST(p.ini, p.mes, p.desde))
          GROUP BY p.tenant_id, p.mes, p.lote_id, p.fazenda_id, p.animal_id
        ), parte AS (
         SELECT d.tenant_id,
            d.mes,
            d.lote_id,
            d.fazenda_id,
            d.animal_id,
            d.peso,
            d.ate,
            (d.peso / sum(d.peso) OVER (PARTITION BY d.tenant_id, d.mes, d.lote_id, d.fazenda_id)) AS fracao
           FROM dias d
        )
 SELECT q.tenant_id,
    q.animal_id,
    g.lote_id AS lote_destino_id,
    g.fazenda_id AS fazenda_destino_id,
    g.mes,
    g.categoria_id,
    q.ate AS data,
    (g.valor * q.fracao) AS valor
   FROM (parte q
     JOIN g ON (((g.tenant_id = q.tenant_id) AND (g.mes = q.mes) AND (NOT (g.lote_id IS DISTINCT FROM q.lote_id)) AND (NOT (g.fazenda_id IS DISTINCT FROM q.fazenda_id)))));

-- Compras em aberto: o gado que está como QUARENTENA só por ainda não ter chegado.
UPDATE public.animais a
   SET status = 'A_CHEGAR', quarentena_ate = NULL
  FROM public.lotes_compra c
 WHERE c.id = a.lote_compra_id AND c.tenant_id = a.tenant_id
   AND c.status IN ('PENDENTE', 'EM_TRANSITO')
   AND a.deleted_at IS NULL AND a.status = 'QUARENTENA';
