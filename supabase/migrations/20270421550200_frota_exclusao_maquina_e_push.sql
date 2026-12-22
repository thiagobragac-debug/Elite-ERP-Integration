-- FRO-05: a exclusão da máquina também considera as tabelas filhas (algumas apagavam em cascata).
-- FRO-20: assinatura de push some junto com o usuário.
CREATE OR REPLACE FUNCTION public.fn_maquina_protege_exclusao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ab int; v_os int; v_ap int; v_rf int; v_outros text;
BEGIN
    SELECT count(*) INTO v_ab FROM public.abastecimentos WHERE maquina_id = OLD.id;
    SELECT count(*) INTO v_os FROM public.manutencao_frota WHERE maquina_id = OLD.id;
    SELECT count(*) INTO v_ap FROM public.frota_apontamentos WHERE maquina_id = OLD.id;
    SELECT count(*) INTO v_rf FROM public.reforma_etapas WHERE maquina_id = OLD.id;
    IF v_ab + v_os + v_ap + v_rf > 0 THEN
        RAISE EXCEPTION 'A máquina "%" tem histórico (% abastecimento(s), % ordem(ns) de serviço, % apontamento(s), % etapa(s) de reforma) e não pode ser excluída. Dê baixa nela: o histórico e os custos ficam preservados.',
            OLD.nome, v_ab, v_os, v_ap, v_rf USING ERRCODE = '23503';
    END IF;
    -- FRO-05: registros que seriam apagados em cascata ou dariam erro cru de chave estrangeira
    SELECT string_agg(t.n, ', ') INTO v_outros FROM (
        SELECT 'documentos' AS n WHERE EXISTS (SELECT 1 FROM public.frota_documentos WHERE maquina_id = OLD.id)
        UNION ALL SELECT 'pneus' WHERE EXISTS (SELECT 1 FROM public.frota_pneus WHERE maquina_id = OLD.id)
        UNION ALL SELECT 'checklists' WHERE EXISTS (SELECT 1 FROM public.frota_checklists WHERE maquina_id = OLD.id)
        UNION ALL SELECT 'ocorrências' WHERE EXISTS (SELECT 1 FROM public.frota_ocorrencias WHERE maquina_id = OLD.id)
        UNION ALL SELECT 'lubrificantes' WHERE EXISTS (SELECT 1 FROM public.frota_lubrificantes WHERE maquina_id = OLD.id)
        UNION ALL SELECT 'trocas de medidor' WHERE EXISTS (SELECT 1 FROM public.frota_medidor_ajustes WHERE maquina_id = OLD.id)
        UNION ALL SELECT 'operações planejadas' WHERE EXISTS (SELECT 1 FROM public.frota_operacoes_planejadas WHERE maquina_id = OLD.id)
        UNION ALL SELECT 'saídas de estoque' WHERE EXISTS (SELECT 1 FROM public.movimentacoes_estoque WHERE maquina_id = OLD.id)
        UNION ALL SELECT 'manejos de pasto' WHERE EXISTS (SELECT 1 FROM public.pasto_manejos WHERE maquina_id = OLD.id)
    ) t;
    IF v_outros IS NOT NULL THEN
        RAISE EXCEPTION 'A máquina "%" tem histórico (%) e não pode ser excluída. Dê baixa nela: o histórico e os custos ficam preservados.',
            OLD.nome, v_outros USING ERRCODE = '23503';
    END IF;
    RETURN OLD;
END;
$function$;

DELETE FROM public.push_subscriptions s WHERE NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = s.user_id);
ALTER TABLE public.push_subscriptions DROP CONSTRAINT IF EXISTS push_subscriptions_user_id_fkey;
ALTER TABLE public.push_subscriptions ADD CONSTRAINT push_subscriptions_user_id_fkey
    FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
