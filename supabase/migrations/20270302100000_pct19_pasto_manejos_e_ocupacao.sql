-- PCT-19 (REB-16 e REB-19, parte 1): estrutura.
--  * pasto_manejos: manejo da pastagem com produto, dose, área, custo, máquina e medição de altura do capim.
--  * pastos: módulo de rotação, altura de entrada/saída e alvos de ocupação/descanso.
--  * vw_pasto_ocupacao: lotação (UA = 450 kg) e ocupação/descanso MEDIDOS a partir de pasto_movimentacoes.
--  * fn_pasto_bloqueio: motivo pelo qual um pasto não pode receber animais (mesmas regras do gatilho trg_valida_pasto_animal).
-- Não altera função viva. Reversível: DROP VIEW vw_pasto_ocupacao; DROP FUNCTION fn_pasto_bloqueio; DROP TABLE pasto_manejos;
-- ALTER TABLE pastos DROP COLUMN modulo, altura_entrada_cm, altura_saida_cm, dias_descanso_alvo, dias_ocupacao_alvo.
-- NUNCA aplicar com `supabase db push`.

ALTER TABLE public.pastos
    ADD COLUMN IF NOT EXISTS modulo             text,
    ADD COLUMN IF NOT EXISTS altura_entrada_cm  numeric,
    ADD COLUMN IF NOT EXISTS altura_saida_cm    numeric,
    ADD COLUMN IF NOT EXISTS dias_descanso_alvo integer,
    ADD COLUMN IF NOT EXISTS dias_ocupacao_alvo integer;

ALTER TABLE public.pastos DROP CONSTRAINT IF EXISTS pastos_alturas_chk;
ALTER TABLE public.pastos ADD CONSTRAINT pastos_alturas_chk CHECK (
    (altura_entrada_cm IS NULL OR altura_entrada_cm > 0)
    AND (altura_saida_cm IS NULL OR altura_saida_cm > 0)
    AND (dias_descanso_alvo IS NULL OR dias_descanso_alvo >= 0)
    AND (dias_ocupacao_alvo IS NULL OR dias_ocupacao_alvo >= 0)) NOT VALID;

CREATE TABLE IF NOT EXISTS public.pasto_manejos (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id        uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id       uuid REFERENCES public.fazendas(id),
    pasto_id         uuid NOT NULL REFERENCES public.pastos(id),
    tipo             text NOT NULL,
    data_manejo      date NOT NULL,
    area_tratada_ha  numeric,
    produto_id       uuid REFERENCES public.produtos(id),
    deposito_id      uuid REFERENCES public.depositos(id),
    quantidade       numeric,
    unidade          text,
    dose_por_ha      numeric,
    custo_unitario   numeric,
    custo_total      numeric NOT NULL DEFAULT 0,
    maquina_id       uuid REFERENCES public.maquinas(id),
    horas_maquina    numeric,
    carencia_dias    integer,
    altura_cm        numeric,
    momento          text,
    movimentacao_id  uuid,
    observacoes      text,
    created_by       uuid,
    created_at       timestamptz NOT NULL DEFAULT now(),
    deleted_at       timestamptz,
    CONSTRAINT pasto_manejos_tipo_chk CHECK (tipo IN
        ('ADUBACAO', 'CALAGEM', 'ROCADA', 'HERBICIDA', 'DEFENSIVO', 'MEDICAO_ALTURA', 'OUTRO')),
    CONSTRAINT pasto_manejos_momento_chk CHECK (momento IS NULL OR momento IN ('ENTRADA', 'SAIDA', 'ROTINA')),
    CONSTRAINT pasto_manejos_valores_chk CHECK (
        (quantidade IS NULL OR quantidade > 0) AND (area_tratada_ha IS NULL OR area_tratada_ha > 0)
        AND (altura_cm IS NULL OR altura_cm > 0) AND custo_total >= 0),
    CONSTRAINT pasto_manejos_altura_chk CHECK (tipo <> 'MEDICAO_ALTURA' OR altura_cm IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS idx_pasto_manejos_pasto ON public.pasto_manejos (tenant_id, pasto_id, data_manejo DESC);
CREATE INDEX IF NOT EXISTS idx_pasto_manejos_fazenda ON public.pasto_manejos (tenant_id, fazenda_id);

COMMENT ON TABLE public.pasto_manejos IS
    'Manejo da pastagem (adubação, calagem, roçada, herbicida, defensivo, medição de altura): produto, dose, área, custo e saída de estoque. Gravado só por registrar_manejo_pasto e mover_animais_de_pasto.';

ALTER TABLE public.pasto_manejos ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.pasto_manejos TO authenticated;
GRANT ALL ON public.pasto_manejos TO service_role;

-- Leitura pelo cliente; a escrita é só das RPCs (funções do dono do banco): o custo e a baixa de estoque não se
-- digitam por fora.
DROP POLICY IF EXISTS pasto_manejos_select ON public.pasto_manejos;
CREATE POLICY pasto_manejos_select ON public.pasto_manejos FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

DROP POLICY IF EXISTS restricao_fazenda ON public.pasto_manejos;
CREATE POLICY restricao_fazenda ON public.pasto_manejos AS RESTRICTIVE FOR ALL TO authenticated
    USING (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
           OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]))
    WITH CHECK (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
           OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]));
DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.pasto_manejos;
CREATE POLICY suporte_restringe_super_admin ON public.pasto_manejos
    AS RESTRICTIVE FOR ALL TO authenticated
    USING ((NOT (SELECT auth_helpers.is_saas_admin()))
           OR (tenant_id IS NULL)
           OR (tenant_id = (SELECT auth_helpers.get_auth_tenant()))
           OR (tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[])))
    WITH CHECK ((NOT (SELECT auth_helpers.is_saas_admin()))
           OR (tenant_id IS NULL)
           OR (tenant_id = (SELECT auth_helpers.get_auth_tenant()))
           OR (tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[])));
DROP TRIGGER IF EXISTS a00_restricao_fazenda ON public.pasto_manejos;
CREATE TRIGGER a00_restricao_fazenda BEFORE INSERT OR UPDATE OR DELETE ON public.pasto_manejos
    FOR EACH ROW EXECUTE FUNCTION public.fn_restricao_fazenda_gatilho();

-- Motivo pelo qual o pasto não recebe animais (NULL = pode receber). Mesmas regras do gatilho trg_valida_pasto_animal,
-- para a RPC recusar ANTES de mexer em qualquer linha e com mensagem de tela.
CREATE OR REPLACE FUNCTION public.fn_pasto_bloqueio(p_tenant_id uuid, p_pasto_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_pasto RECORD;
    v_fim   date;
    v_hoje  date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    SELECT tenant_id, nome, status, deleted_at, data_ultima_fertilizacao, carencia_ate
      INTO v_pasto FROM public.pastos WHERE id = p_pasto_id;
    IF NOT FOUND OR v_pasto.tenant_id IS DISTINCT FROM p_tenant_id THEN
        RETURN 'Pasto de destino não encontrado.';
    END IF;
    IF v_pasto.deleted_at IS NOT NULL THEN
        RETURN format('O pasto "%s" foi excluído e não aceita animais.', v_pasto.nome);
    END IF;
    IF v_pasto.status = 'em_reforma' THEN
        RETURN format('O pasto "%s" está em reforma e não aceita novos animais.', v_pasto.nome);
    END IF;
    v_fim := public.pasto_carencia_fim(v_pasto.data_ultima_fertilizacao, v_pasto.carencia_ate,
                                       public.fn_carencia_adubacao_dias(v_pasto.tenant_id));
    IF v_fim IS NOT NULL AND v_fim > v_hoje THEN
        RETURN format('O pasto "%s" está em carência química até %s (faltam %s dia(s)).',
                      v_pasto.nome, to_char(v_fim, 'DD/MM/YYYY'), (v_fim - v_hoje));
    END IF;
    RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_pasto_bloqueio(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_pasto_bloqueio(uuid, uuid) TO service_role;

-- Lotação e ocupação reais por pasto. UA = peso vivo / 450 kg (animal sem peso conta 1 UA, como no resto do sistema).
-- "ocupado_desde" = menor data de entrada, no pasto, entre os animais que estão nele agora (sem registro de movimentação:
-- dia do cadastro); "vazio_desde" = última saída registrada, só quando o pasto está sem animais.
CREATE OR REPLACE VIEW public.vw_pasto_ocupacao WITH (security_invoker = true) AS
WITH hoje AS (SELECT (now() AT TIME ZONE 'America/Sao_Paulo')::date AS d),
atuais AS (
    SELECT a.pasto_id, a.tenant_id, a.lote_id,
           CASE WHEN COALESCE(a.peso_atual, 0) > 0 THEN a.peso_atual / 450.0 ELSE 1 END AS ua,
           COALESCE(
               (SELECT max(m.data_entrada) FROM public.pasto_movimentacoes m
                 WHERE m.tenant_id = a.tenant_id AND m.animal_id = a.id AND m.pasto_destino_id = a.pasto_id),
               (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS entrou_em
      FROM public.animais a
     WHERE a.pasto_id IS NOT NULL AND a.deleted_at IS NULL AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
),
ocup AS (
    SELECT pasto_id, count(*)::int AS cabecas, sum(ua) AS ua, min(entrou_em) AS ocupado_desde,
           count(DISTINCT lote_id) FILTER (WHERE lote_id IS NOT NULL)::int AS lotes
      FROM atuais GROUP BY pasto_id
),
saidas AS (
    SELECT m.pasto_origem_id AS pasto_id, max(m.data_saida) AS ultima_saida
      FROM public.pasto_movimentacoes m WHERE m.pasto_origem_id IS NOT NULL GROUP BY 1
)
SELECT p.id AS pasto_id, p.tenant_id, p.fazenda_id, p.nome, p.modulo, p.area, p.status, p.capacidade_ua,
       COALESCE(o.cabecas, 0) AS cabecas,
       COALESCE(o.ua, 0)::numeric AS ua,
       CASE WHEN p.area > 0 THEN COALESCE(o.ua, 0) / p.area END AS ua_ha,
       COALESCE(o.lotes, 0) AS lotes,
       o.ocupado_desde,
       CASE WHEN o.pasto_id IS NULL THEN s.ultima_saida END AS vazio_desde,
       CASE WHEN o.pasto_id IS NOT NULL THEN (SELECT d FROM hoje) - o.ocupado_desde END AS dias_ocupado,
       CASE WHEN o.pasto_id IS NULL AND s.ultima_saida IS NOT NULL THEN (SELECT d FROM hoje) - s.ultima_saida END AS dias_descanso,
       p.dias_ocupacao_alvo, p.dias_descanso_alvo, p.altura_entrada_cm, p.altura_saida_cm,
       h.altura_cm AS ultima_altura_cm, h.data_manejo AS ultima_altura_em, h.momento AS ultima_altura_momento
  FROM public.pastos p
  LEFT JOIN ocup o ON o.pasto_id = p.id
  LEFT JOIN saidas s ON s.pasto_id = p.id
  LEFT JOIN LATERAL (
        SELECT m.altura_cm, m.data_manejo, m.momento FROM public.pasto_manejos m
         WHERE m.pasto_id = p.id AND m.tipo = 'MEDICAO_ALTURA' AND m.deleted_at IS NULL
         ORDER BY m.data_manejo DESC, m.created_at DESC LIMIT 1) h ON true
 WHERE p.deleted_at IS NULL;
GRANT SELECT ON public.vw_pasto_ocupacao TO authenticated, service_role;
