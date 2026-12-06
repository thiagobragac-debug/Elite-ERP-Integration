-- Romaneios: motivo obrigatório no cancelamento + registro na linha do tempo.
--
-- Antes: cancel_romaneio(p_id, p_tenant_id) cancelava sem dizer por quê e o
-- histórico só dizia "Alteração de status". Agora o motivo (mín. 5 caracteres)
-- é obrigatório, fica em romaneios.motivo_cancelamento e entra no histórico.

ALTER TABLE public.romaneios
    ADD COLUMN IF NOT EXISTS motivo_cancelamento text;

-- Histórico: usa o motivo quando o romaneio é cancelado.
CREATE OR REPLACE FUNCTION public.log_romaneio_status_change()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO public.romaneio_historico (romaneio_id, tenant_id, status_anterior, status_novo, usuario_id, observacao)
        VALUES (NEW.id, NEW.tenant_id, NULL, NEW.status, auth.uid(), 'Criação de romaneio');
    ELSIF TG_OP = 'UPDATE' AND OLD.status IS DISTINCT FROM NEW.status THEN
        INSERT INTO public.romaneio_historico (romaneio_id, tenant_id, status_anterior, status_novo, usuario_id, observacao)
        VALUES (
            NEW.id, NEW.tenant_id, OLD.status, NEW.status, auth.uid(),
            CASE
                WHEN NEW.status = 'Cancelado' AND NEW.motivo_cancelamento IS NOT NULL
                    THEN 'Cancelado: ' || NEW.motivo_cancelamento
                WHEN NEW.status = 'Em Trânsito' THEN 'Saída da fazenda confirmada'
                WHEN NEW.status = 'Concluído'   THEN 'Chegada ao destino confirmada'
                ELSE 'Alteração de status'
            END
        );
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- Troca a assinatura (2 → 3 argumentos): remove a antiga para não haver overload.
DROP FUNCTION IF EXISTS public.cancel_romaneio(uuid, uuid);

CREATE OR REPLACE FUNCTION public.cancel_romaneio(p_id uuid, p_tenant_id uuid, p_motivo text)
RETURNS void AS $$
DECLARE
    v_auth_tenant uuid;
    v_motivo text := btrim(coalesce(p_motivo, ''));
    v_count int;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    IF char_length(v_motivo) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do cancelamento (mínimo de 5 caracteres).';
    END IF;
    IF char_length(v_motivo) > 300 THEN
        RAISE EXCEPTION 'O motivo do cancelamento deve ter no máximo 300 caracteres.';
    END IF;

    UPDATE romaneios
       SET status = 'Cancelado', motivo_cancelamento = v_motivo
     WHERE id = p_id AND tenant_id = v_auth_tenant AND status IN ('Pendente', 'Em Trânsito');
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 0 THEN
        RAISE EXCEPTION 'Romaneio não encontrado ou já está Concluído/Cancelado — não é possível cancelar.';
    END IF;

    UPDATE animais
       SET status = 'ATIVO', romaneio_id = NULL
     WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

GRANT EXECUTE ON FUNCTION public.cancel_romaneio(uuid, uuid, text) TO authenticated;

NOTIFY pgrst, 'reload schema';
