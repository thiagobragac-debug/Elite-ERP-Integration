-- Exclusões lógicas (soft-delete) que falhavam em silêncio.
--
-- Quatro RPCs rodam como SECURITY INVOKER: quando o usuário não tem permissão (RLS) ou o id não
-- existe, o UPDATE afeta 0 linhas e a função "terminava com sucesso". A tela mostrava "excluído" e
-- o registro continuava lá. Agora, se nenhuma linha foi alterada, a função levanta erro com
-- mensagem clara (a tela já exibe o erro e desfaz a atualização otimista).
-- A segurança continua sendo da RLS; esta migração só impede o falso sucesso.

CREATE OR REPLACE FUNCTION public.rpc_soft_delete_animal(p_id uuid, p_tenant_id uuid)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
  v_linhas integer;
BEGIN
  UPDATE public.animais
     SET deleted_at = NOW(), status = 'EXCLUIDO'
   WHERE id = p_id AND tenant_id = p_tenant_id;
  GET DIAGNOSTICS v_linhas = ROW_COUNT;
  IF v_linhas = 0 THEN
    RAISE EXCEPTION 'Animal não encontrado ou sem permissão para excluir.' USING ERRCODE = '42501';
  END IF;

  -- marca as pesagens do animal (uma vez só: não repete o prefixo em chamadas repetidas)
  UPDATE public.pesagens
     SET observacao = '[EXCLUIDO] ' || COALESCE(observacao, '')
   WHERE animal_id = p_id AND tenant_id = p_tenant_id
     AND COALESCE(observacao, '') NOT LIKE '[EXCLUIDO]%';
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_soft_delete_confinamento(p_id uuid, p_tenant_id uuid)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
  v_linhas integer;
BEGIN
  UPDATE public.confinamento
     SET status = 'INATIVO', deleted_at = NOW()
   WHERE id = p_id AND tenant_id = p_tenant_id;
  GET DIAGNOSTICS v_linhas = ROW_COUNT;
  IF v_linhas = 0 THEN
    RAISE EXCEPTION 'Confinamento não encontrado ou sem permissão para excluir.' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_soft_delete_dieta(p_id uuid, p_tenant_id uuid)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
  v_linhas integer;
BEGIN
  UPDATE public.dietas
     SET deleted_at = NOW()
   WHERE id = p_id AND tenant_id = p_tenant_id;
  GET DIAGNOSTICS v_linhas = ROW_COUNT;
  IF v_linhas = 0 THEN
    RAISE EXCEPTION 'Dieta não encontrada ou sem permissão para excluir.' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.rpc_soft_delete_evento_reprodutivo(p_id uuid, p_tenant_id uuid)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
  v_linhas integer;
BEGIN
  UPDATE public.eventos_reprodutivos
     SET deleted_at = NOW()
   WHERE id = p_id AND tenant_id = p_tenant_id;
  GET DIAGNOSTICS v_linhas = ROW_COUNT;
  IF v_linhas = 0 THEN
    RAISE EXCEPTION 'Evento não encontrado ou sem permissão para excluir.' USING ERRCODE = '42501';
  END IF;
END;
$$;
