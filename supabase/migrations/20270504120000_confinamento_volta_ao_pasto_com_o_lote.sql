-- Lote 14 (CONF-04): saída para recria/pasto leva o lote inteiro ao pasto escolhido. Antes o lote era desfeito e os
-- animais ficavam sem lote e sem pasto.
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.encerrar_ciclo_confinamento(uuid,uuid,date,numeric,text,text,boolean)', '63e93eef9114b5ce1ee6f776e066b842')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

DROP FUNCTION public.encerrar_ciclo_confinamento(uuid, uuid, date, numeric, text, text, boolean);
CREATE OR REPLACE FUNCTION public.encerrar_ciclo_confinamento(p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric, p_destino text, p_gta text, p_liberar_animais boolean DEFAULT false, p_pasto_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := p_tenant_id;
    v_hoje     date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_ciclo    RECORD;
    v_destino  text := upper(btrim(COALESCE(p_destino, '')));
    v_bloq     int;
    v_lib      date;
    v_liberados int := 0;
    v_f        jsonb;
    v_mov      jsonb;
BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_confinamento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para encerrar ciclos de confinamento.';
    END IF;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT id, lote_id, data_inicio, status INTO v_ciclo
      FROM confinamento
     WHERE id = p_id AND tenant_id = v_tenant AND deleted_at IS NULL
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Curral não encontrado.';
    END IF;
    IF v_ciclo.status = 'archived' THEN
        RAISE EXCEPTION 'Este curral não está mais ativo (já foi encerrado). Atualize a página.';
    END IF;

    IF p_data_fim IS NULL OR p_data_fim > v_hoje THEN
        RAISE EXCEPTION 'A data de saída não pode ser futura.';
    END IF;
    IF v_ciclo.data_inicio IS NOT NULL AND p_data_fim < v_ciclo.data_inicio THEN
        RAISE EXCEPTION 'A data de saída não pode ser anterior à entrada (%).', v_ciclo.data_inicio;
    END IF;
    IF p_peso_final IS NULL OR p_peso_final <= 0 OR p_peso_final > 1500 THEN
        RAISE EXCEPTION 'Peso médio de saída inválido (informe entre 1 e 1500 kg).';
    END IF;
    IF v_destino NOT IN ('ABATE', 'PASTO', 'VENDA', 'OUTRO') THEN
        RAISE EXCEPTION 'Destino inválido: %.', COALESCE(p_destino, '(vazio)');
    END IF;
    IF v_destino IN ('ABATE', 'VENDA') AND NULLIF(btrim(COALESCE(p_gta, '')), '') IS NULL THEN
        RAISE EXCEPTION 'A GTA é obrigatória para o destino selecionado.';
    END IF;

    -- BOV-A-06: para abate ou venda os animais saem por romaneio (ou venda) ANTES de encerrar o curral;
    -- senão eles continuariam ativos no lote, recebendo custo, com o ciclo já fechado.
    IF v_destino IN ('ABATE', 'VENDA') AND v_ciclo.lote_id IS NOT NULL THEN
        SELECT count(*) INTO v_bloq FROM animais a
         WHERE a.tenant_id = v_tenant AND a.deleted_at IS NULL AND a.lote_id = v_ciclo.lote_id
           AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA');
        IF v_bloq > 0 THEN
            RAISE EXCEPTION 'Ainda há % animal(is) do lote fora de romaneio. Monte o romaneio (ou registre a venda) antes de encerrar o curral, ou remaneje os animais que vão ficar.', v_bloq;
        END IF;
    END IF;

    -- Abate: animal em carência de abate na data de saída não pode sair (mesma regra do embarque).
    IF v_destino = 'ABATE' AND v_ciclo.lote_id IS NOT NULL THEN
        SELECT count(DISTINCT a.id), max(c.liberacao) INTO v_bloq, v_lib
          FROM public.fn_animais_em_carencia_abate(v_tenant, p_data_fim) c
          JOIN animais a ON a.id = c.animal_id AND a.tenant_id = v_tenant AND a.deleted_at IS NULL
                        AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         WHERE a.lote_id = v_ciclo.lote_id;
        IF v_bloq > 0 THEN
            RAISE EXCEPTION 'Bloqueio sanitário: % animal(is) do lote estão em carência de abate (liberação em %). Aguarde a liberação ou escolha outro destino.',
                v_bloq, to_char(v_lib, 'DD/MM/YYYY');
        END IF;
    END IF;

    -- Tudo calculado aqui: nenhum número vindo do navegador vale (CONF-01).
    v_f := public.fn_confinamento_fechamento(v_tenant, p_id, p_data_fim, p_peso_final);

    UPDATE confinamento
       SET data_fim = p_data_fim,
           peso_final = p_peso_final,
           destino = v_destino,
           status = 'archived',
           gmd_realizado = (v_f->>'gmd_realizado')::numeric,
           dof_real = (v_f->>'dof_real')::int,
           arrobas_produzidas = (v_f->>'arrobas_produzidas')::numeric,
           custo_total_ciclo = (v_f->>'custo_total_ciclo')::numeric,
           cabecas_entrada = (v_f->>'cabecas_entrada')::int,
           cabecas_saida = (v_f->>'cabecas_saida')::int,
           mortes = (v_f->>'mortes')::int,
           mortalidade_pct = (v_f->>'mortalidade_pct')::numeric,
           animal_dias = (v_f->>'animal_dias')::numeric::int,
           custo_aquisicao = (v_f->>'custo_aquisicao')::numeric,
           custo_nutricao = (v_f->>'custo_nutricao')::numeric,
           custo_sanidade = (v_f->>'custo_sanidade')::numeric,
           custo_operacional = (v_f->>'custo_operacional')::numeric,
           custo_outros = (v_f->>'custo_outros')::numeric,
           gta = NULLIF(btrim(COALESCE(p_gta, '')), '')
     WHERE id = p_id;

    -- CONF-04: recria/pasto leva o lote (animais vivos) para o pasto escolhido, com histórico de ocupação; o lote
    -- continua o mesmo. Abate e venda têm fluxo próprio (romaneio).
    IF v_destino = 'PASTO' AND COALESCE(p_liberar_animais, false) AND v_ciclo.lote_id IS NOT NULL THEN
        SELECT count(*) INTO v_liberados FROM animais
         WHERE tenant_id = v_tenant AND lote_id = v_ciclo.lote_id AND deleted_at IS NULL
           AND upper(status) IN ('ATIVO', 'QUARENTENA');
        IF v_liberados > 0 THEN
            IF p_pasto_id IS NULL THEN
                RAISE EXCEPTION 'PASTO_DESTINO: escolha o pasto que vai receber os animais.' USING ERRCODE = 'P0001';
            END IF;
            v_mov := public.mover_lote_de_pasto(v_ciclo.lote_id, p_pasto_id, p_data_fim, 'Saída do confinamento');
            -- lote que já estava nesse pasto não precisa ser movido
            IF NOT COALESCE((v_mov->>'success')::boolean, false) AND v_mov->>'error' IS DISTINCT FROM 'O lote já está nesse pasto.' THEN
                RAISE EXCEPTION '%', v_mov->>'error' USING ERRCODE = 'P0001';
            END IF;
        END IF;
    END IF;

    -- Custo e margem só voltam para quem lê o Financeiro (a função é DEFINER).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        v_f := v_f - ARRAY['custo_aquisicao', 'custo_nutricao', 'custo_sanidade', 'custo_operacional', 'custo_outros',
                           'custo_total_ciclo', 'custo_cabeca_dia', 'custo_arroba', 'receita', 'margem', 'margem_cabeca'];
    END IF;
    RETURN v_f || jsonb_build_object('success', true, 'animais_liberados', v_liberados);
END;
$function$;
REVOKE ALL ON FUNCTION public.encerrar_ciclo_confinamento(uuid, uuid, date, numeric, text, text, boolean, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.encerrar_ciclo_confinamento(uuid, uuid, date, numeric, text, text, boolean, uuid) TO authenticated, service_role;
