-- ============================================================================
-- Lotes: regras de negócio no BANCO + isolamento de empresa nas RPCs
--
-- Problema (revisão da tela /bovinocultura/lote, 2026-12-06):
--  * assign_animals / relocate_animals / processar_lote_pendente são
--    SECURITY DEFINER e confiavam no p_tenant_id enviado pelo navegador
--    (sem checar auth.uid) -> uma chamada direta podia operar em outra empresa.
--  * Capacidade, sexo permitido, brinco eletrônico (SISBOV) e status do lote só
--    eram validados na tela; qualquer outro caminho que chamasse a RPC ignorava.
--  * relocate_animals não conferia se o animal estava mesmo no lote de origem;
--    todas gravavam histórico até para animais que NÃO foram movidos;
--    processar_lote_pendente rodava em lote que não estava PENDENTE.
--
-- Aplicar NO TERMINAL (nunca `supabase db push`):
--   cd C:\Saas
--   npx supabase db query --linked -f supabase\migrations\20260907100000_lotes_regras_e_tenant_nas_rpcs.sql
--
-- Compatível: assinaturas e chaves de retorno ({success, error, assigned|
-- transferred|activated, requer_gta}) são as mesmas; o front não precisa mudar.
-- ============================================================================

-- ── 1. Autorização de empresa ───────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_tenant_autorizado(p_tenant_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'auth_helpers', 'auth'
AS $$
  SELECT p_tenant_id IS NOT NULL AND (
       coalesce(auth.role(), '') = 'service_role'
    OR p_tenant_id = auth_helpers.get_auth_tenant()
    OR EXISTS (SELECT 1 FROM public.profiles p
               WHERE p.id = (SELECT auth.uid()) AND upper(p.role) = 'SAAS_ADMIN')
  );
$$;

-- ── 2. Validação das regras do lote de destino ──────────────────────────────
-- Devolve NULL se pode receber, ou a mensagem de erro em português.
CREATE OR REPLACE FUNCTION public.fn_lote_validar_entrada(
  p_lote_id         uuid,
  p_tenant_id       uuid,
  p_animal_ids      uuid[],
  p_status_esperado text DEFAULT 'ATIVO'
)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_lote      public.lotes%ROWTYPE;
  v_ocupacao  int;
  v_entrando  int;
  v_viol      int;
BEGIN
  SELECT * INTO v_lote
  FROM public.lotes
  WHERE id = p_lote_id AND tenant_id = p_tenant_id AND deleted_at IS NULL;

  IF NOT FOUND THEN
    RETURN 'Lote não encontrado ou sem permissão.';
  END IF;

  IF upper(coalesce(v_lote.status, 'ATIVO')) <> p_status_esperado THEN
    RETURN format('O lote "%s" está %s e não pode receber animais por esta operação.',
                  v_lote.nome, coalesce(v_lote.status, 'ATIVO'));
  END IF;

  -- Capacidade (0/nulo = sem limite). Ocupam vaga todos os animais do lote que
  -- não saíram (abatido/morto/vendido não contam).
  IF coalesce(v_lote.capacidade, 0) > 0 THEN
    SELECT count(*) INTO v_ocupacao
    FROM public.animais
    WHERE tenant_id = p_tenant_id AND lote_id = p_lote_id AND deleted_at IS NULL
      AND status NOT IN ('ABATIDO', 'MORTO', 'VENDIDO');

    SELECT count(*) INTO v_entrando
    FROM public.animais
    WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
      AND lote_id IS DISTINCT FROM p_lote_id;

    IF v_ocupacao + v_entrando > v_lote.capacidade THEN
      RETURN format('Capacidade excedida no lote "%s": %s de %s cabeças ocupadas e %s solicitadas.',
                    v_lote.nome, v_ocupacao, v_lote.capacidade, v_entrando);
    END IF;
  END IF;

  -- Sexo permitido (MACHO/FEMEA no lote; M/F no animal). Animal sem sexo
  -- cadastrado não é barrado (mesmo critério da tela).
  IF upper(coalesce(v_lote.sexo_permitido, 'MISTO')) IN ('MACHO', 'FEMEA') THEN
    SELECT count(*) INTO v_viol
    FROM public.animais
    WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
      AND sexo IS NOT NULL AND btrim(sexo) <> ''
      AND upper(left(sexo, 1)) <> upper(left(v_lote.sexo_permitido, 1));
    IF v_viol > 0 THEN
      RETURN format('O lote "%s" aceita apenas %s: %s animal(is) selecionado(s) não atendem.',
                    v_lote.nome,
                    CASE WHEN upper(v_lote.sexo_permitido) = 'MACHO' THEN 'machos' ELSE 'fêmeas' END,
                    v_viol);
    END IF;
  END IF;

  -- Rastreabilidade (brinco eletrônico/SISBOV).
  IF coalesce(v_lote.exige_rastreabilidade, false) THEN
    SELECT count(*) INTO v_viol
    FROM public.animais
    WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
      AND coalesce(btrim(brinco_eletronico), '') = '';
    IF v_viol > 0 THEN
      RETURN format('O lote "%s" exige brinco eletrônico: %s animal(is) selecionado(s) sem identificação.',
                    v_lote.nome, v_viol);
    END IF;
  END IF;

  RETURN NULL;
END;
$$;

-- Helpers internos: só as RPCs (SECURITY DEFINER) as chamam.
REVOKE ALL ON FUNCTION public.fn_lote_validar_entrada(uuid, uuid, uuid[], text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_tenant_autorizado(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_tenant_autorizado(uuid) TO authenticated, service_role;

-- ── 3. assign_animals ───────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.assign_animals(
  p_animal_ids   uuid[],
  p_target_lot_id uuid,
  p_date         date,
  p_motivo       text,
  p_tenant_id    uuid,
  p_user_id      uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_target_fazenda_id uuid;
  v_elegiveis         uuid[];
  v_erro              text;
  v_count             int;
BEGIN
  IF NOT public.fn_tenant_autorizado(p_tenant_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
  END IF;

  IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Nenhum animal informado.');
  END IF;
  IF p_target_lot_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Lote de destino não informado.');
  END IF;

  -- Só animais ATIVOS, da empresa, sem lote (idempotência do fluxo de associação).
  SELECT coalesce(array_agg(id), '{}') INTO v_elegiveis
  FROM public.animais
  WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
    AND status = 'ATIVO' AND lote_id IS NULL AND deleted_at IS NULL;

  IF coalesce(array_length(v_elegiveis, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false,
      'error', 'Nenhum animal válido encontrado. Os animais já podem estar vinculados a um lote.');
  END IF;

  v_erro := public.fn_lote_validar_entrada(p_target_lot_id, p_tenant_id, v_elegiveis, 'ATIVO');
  IF v_erro IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', v_erro);
  END IF;

  SELECT fazenda_id INTO v_target_fazenda_id
  FROM public.lotes WHERE id = p_target_lot_id AND tenant_id = p_tenant_id;

  -- Move e registra histórico APENAS dos animais realmente movidos.
  WITH movidos AS (
    UPDATE public.animais
    SET lote_id = p_target_lot_id, updated_at = now()
    WHERE id = ANY(v_elegiveis) AND tenant_id = p_tenant_id AND lote_id IS NULL
    RETURNING id
  )
  INSERT INTO public.historico_movimentacao_animal (
    animal_id, lote_origem_id, lote_destino_id, data_movimentacao, motivo,
    tenant_id, fazenda_id, fazenda_origem_id, requer_gta, gta_confirmada, user_id
  )
  SELECT id, NULL, p_target_lot_id, (p_date::text || ' 12:00:00-03:00')::timestamptz, p_motivo,
         p_tenant_id, v_target_fazenda_id, NULL, false, false, coalesce(auth.uid(), p_user_id)
  FROM movidos;

  GET DIAGNOSTICS v_count = ROW_COUNT;

  RETURN jsonb_build_object('success', true, 'assigned', v_count);
END;
$$;

-- ── 4. relocate_animals ─────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.relocate_animals(
  p_animal_ids     uuid[],
  p_source_lot_id  uuid,
  p_target_lot_id  uuid,
  p_date           date,
  p_motivo         text,
  p_tenant_id      uuid,
  p_user_id        uuid,
  p_gta_confirmada boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_source_fazenda_id uuid;
  v_target_fazenda_id uuid;
  v_requer_gta        boolean := false;
  v_elegiveis         uuid[];
  v_erro              text;
  v_count             int;
BEGIN
  IF NOT public.fn_tenant_autorizado(p_tenant_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
  END IF;

  IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Nenhum animal informado.');
  END IF;
  IF p_source_lot_id IS NULL OR p_target_lot_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Informe o lote de origem e o de destino.');
  END IF;
  IF p_source_lot_id = p_target_lot_id THEN
    RETURN jsonb_build_object('success', false, 'error', 'Lote de origem e destino são iguais.');
  END IF;

  SELECT fazenda_id INTO v_source_fazenda_id
  FROM public.lotes WHERE id = p_source_lot_id AND tenant_id = p_tenant_id AND deleted_at IS NULL;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Lote de origem não encontrado ou sem permissão.');
  END IF;

  -- Só animais ATIVOS que estão de fato no lote de origem.
  SELECT coalesce(array_agg(id), '{}') INTO v_elegiveis
  FROM public.animais
  WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
    AND status = 'ATIVO' AND lote_id = p_source_lot_id AND deleted_at IS NULL;

  IF coalesce(array_length(v_elegiveis, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false,
      'error', 'Nenhum animal ativo do lote de origem foi encontrado. Verifique a seleção.');
  END IF;

  v_erro := public.fn_lote_validar_entrada(p_target_lot_id, p_tenant_id, v_elegiveis, 'ATIVO');
  IF v_erro IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', v_erro);
  END IF;

  SELECT fazenda_id INTO v_target_fazenda_id
  FROM public.lotes WHERE id = p_target_lot_id AND tenant_id = p_tenant_id;

  v_requer_gta := (v_source_fazenda_id IS DISTINCT FROM v_target_fazenda_id)
                  AND v_source_fazenda_id IS NOT NULL
                  AND v_target_fazenda_id IS NOT NULL;

  IF v_requer_gta AND NOT coalesce(p_gta_confirmada, false) THEN
    RETURN jsonb_build_object('success', false,
      'error', 'Movimentação entre fazendas requer confirmação de GTA.',
      'requer_gta', true);
  END IF;

  WITH movidos AS (
    UPDATE public.animais
    SET lote_id = p_target_lot_id, updated_at = now()
    WHERE id = ANY(v_elegiveis) AND tenant_id = p_tenant_id AND lote_id = p_source_lot_id
    RETURNING id
  )
  INSERT INTO public.historico_movimentacao_animal (
    animal_id, lote_origem_id, lote_destino_id, data_movimentacao, motivo,
    tenant_id, fazenda_id, fazenda_origem_id, requer_gta, gta_confirmada, user_id
  )
  SELECT id, p_source_lot_id, p_target_lot_id, (p_date::text || ' 12:00:00-03:00')::timestamptz, p_motivo,
         p_tenant_id, v_target_fazenda_id, v_source_fazenda_id, v_requer_gta,
         coalesce(p_gta_confirmada, false), coalesce(auth.uid(), p_user_id)
  FROM movidos;

  GET DIAGNOSTICS v_count = ROW_COUNT;

  RETURN jsonb_build_object('success', true, 'transferred', v_count, 'requer_gta', v_requer_gta);
END;
$$;

-- ── 5. processar_lote_pendente ──────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.processar_lote_pendente(
  p_lote_id             uuid,
  p_animal_ids          uuid[],
  p_peso_medio_entrada  numeric,
  p_data_recebimento    date,
  p_motivo              text,
  p_tenant_id           uuid,
  p_user_id             uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_fazenda_id uuid;
  v_elegiveis  uuid[];
  v_erro       text;
  v_activated  int := 0;
BEGIN
  IF NOT public.fn_tenant_autorizado(p_tenant_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
  END IF;

  IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Selecione ao menos um animal.');
  END IF;
  IF p_data_recebimento IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Informe a data de recebimento.');
  END IF;
  IF p_peso_medio_entrada IS NOT NULL AND p_peso_medio_entrada <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Peso médio de entrada inválido.');
  END IF;

  -- Só animais ATIVOS, da empresa, ainda sem lote.
  SELECT coalesce(array_agg(id), '{}') INTO v_elegiveis
  FROM public.animais
  WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
    AND status = 'ATIVO' AND lote_id IS NULL AND deleted_at IS NULL;

  IF coalesce(array_length(v_elegiveis, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false,
      'error', 'Nenhum animal válido: já estão em outro lote ou não estão ativos.');
  END IF;

  -- Lote precisa estar PENDENTE (aqui sim; reprocessar um lote ativo reiniciaria a data de início).
  v_erro := public.fn_lote_validar_entrada(p_lote_id, p_tenant_id, v_elegiveis, 'PENDENTE');
  IF v_erro IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', v_erro);
  END IF;

  SELECT fazenda_id INTO v_fazenda_id
  FROM public.lotes WHERE id = p_lote_id AND tenant_id = p_tenant_id;

  WITH vinculados AS (
    UPDATE public.animais
    SET lote_id    = p_lote_id,
        peso_atual = CASE WHEN peso_atual IS NULL OR peso_atual = 0
                          THEN p_peso_medio_entrada ELSE peso_atual END
    WHERE id = ANY(v_elegiveis) AND tenant_id = p_tenant_id AND lote_id IS NULL
    RETURNING id
  )
  INSERT INTO public.historico_movimentacao_animal
    (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id,
     data_movimentacao, motivo, user_id)
  SELECT p_tenant_id, v_fazenda_id, id, NULL, p_lote_id,
         (p_data_recebimento::text || ' 12:00:00-03:00')::timestamptz, p_motivo,
         coalesce(auth.uid(), p_user_id)
  FROM vinculados;

  GET DIAGNOSTICS v_activated = ROW_COUNT;

  UPDATE public.lotes
  SET status              = 'ATIVO',
      data_inicio         = p_data_recebimento,
      quantidade_recebida = v_activated,
      updated_at          = now()
  WHERE id = p_lote_id AND tenant_id = p_tenant_id;

  RETURN jsonb_build_object('success', true, 'activated', v_activated, 'lote_id', p_lote_id);

EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

-- ── 6. Restrições de integridade na tabela (só em linhas novas/alteradas) ───
-- NOT VALID: não reprocessa o histórico, mas passa a valer para inserts/updates.
ALTER TABLE public.lotes DROP CONSTRAINT IF EXISTS lotes_sexo_permitido_chk;
ALTER TABLE public.lotes ADD CONSTRAINT lotes_sexo_permitido_chk
  CHECK (sexo_permitido IS NULL OR sexo_permitido IN ('MISTO', 'MACHO', 'FEMEA')) NOT VALID;

ALTER TABLE public.lotes DROP CONSTRAINT IF EXISTS lotes_status_chk;
ALTER TABLE public.lotes ADD CONSTRAINT lotes_status_chk
  CHECK (status IS NULL OR upper(status) IN ('ATIVO', 'PENDENTE', 'ARQUIVADO', 'FINALIZADO')) NOT VALID;

ALTER TABLE public.lotes DROP CONSTRAINT IF EXISTS lotes_capacidade_chk;
ALTER TABLE public.lotes ADD CONSTRAINT lotes_capacidade_chk
  CHECK (capacidade IS NULL OR capacidade >= 0) NOT VALID;

-- Nome único por empresa entre lotes não excluídos (sem diferenciar maiúsculas).
-- Se já houver duplicados este índice falha; a consulta de conferência retornou 0 em 2026-12-06.
CREATE UNIQUE INDEX IF NOT EXISTS uq_lotes_tenant_nome_ativo
  ON public.lotes (tenant_id, upper(btrim(nome)))
  WHERE deleted_at IS NULL;
