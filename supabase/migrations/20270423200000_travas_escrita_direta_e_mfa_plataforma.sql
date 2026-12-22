-- Lote 3 da análise de 22/12/2026 (A-03 e A-09).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270423200000_travas_escrita_direta_e_mfa_plataforma.sql
-- NUNCA usar db push.
--
-- Conferido no banco antes: produtos, movimentações, embalagens, frota, estação de monta e os
-- painéis da plataforma já exigiam permissão. Faltava:
--   1. quem tinha "write" mudava situação, baixa, venda e peso do animal direto pela API;
--   2. nota de entrada podia ser apagada direto (estoque e título órfãos);
--   3. nota de saída ativa podia ser apagada ou marcada como cancelada sem estornar;
--   4. o dono da plataforma valia como administrador mesmo sem o segundo fator.

-- "Direto" = o comando veio do cliente (API), sem nenhuma função do sistema no caminho.
-- Recebe a pilha (PG_CONTEXT) do gatilho: nela só aparece o próprio gatilho.
CREATE OR REPLACE FUNCTION public.fn_escrita_direta(p_pilha text, p_usuario text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $fn$
  SELECT p_usuario IN ('authenticated', 'anon')
     AND (SELECT count(*) FROM regexp_matches(p_pilha, '(PL/pgSQL|SQL) function ', 'g')) <= 1
$fn$;

CREATE OR REPLACE FUNCTION public.trg_animal_colunas_protegidas()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_pilha text;
BEGIN
  IF NEW.status IS NOT DISTINCT FROM OLD.status
     AND NEW.deleted_at IS NOT DISTINCT FROM OLD.deleted_at
     AND NEW.tenant_id IS NOT DISTINCT FROM OLD.tenant_id
     AND NEW.romaneio_id IS NOT DISTINCT FROM OLD.romaneio_id
     AND NEW.valor_venda IS NOT DISTINCT FROM OLD.valor_venda
     AND NEW.peso_atual IS NOT DISTINCT FROM OLD.peso_atual
     AND NEW.baixa_data IS NOT DISTINCT FROM OLD.baixa_data
     AND NEW.baixa_tipo IS NOT DISTINCT FROM OLD.baixa_tipo
     AND NEW.baixa_motivo IS NOT DISTINCT FROM OLD.baixa_motivo
     AND NEW.baixa_causa IS NOT DISTINCT FROM OLD.baixa_causa
     AND NEW.baixa_valor IS NOT DISTINCT FROM OLD.baixa_valor THEN
    RETURN NEW;
  END IF;
  GET DIAGNOSTICS v_pilha = PG_CONTEXT;
  IF public.fn_escrita_direta(v_pilha, current_user::text) THEN
    RAISE EXCEPTION 'Situação, baixa, venda e peso do animal não se alteram pela edição. Use Baixa, Romaneio ou Pesagem.'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END
$fn$;

-- "zz_": depois do gatilho que padroniza a grafia do status.
DROP TRIGGER IF EXISTS zz_animal_colunas_protegidas ON public.animais;
CREATE TRIGGER zz_animal_colunas_protegidas
  BEFORE UPDATE ON public.animais
  FOR EACH ROW EXECUTE FUNCTION public.trg_animal_colunas_protegidas();

CREATE OR REPLACE FUNCTION public.trg_nota_entrada_so_pela_rpc()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_pilha text;
BEGIN
  GET DIAGNOSTICS v_pilha = PG_CONTEXT;
  IF public.fn_escrita_direta(v_pilha, current_user::text) THEN
    RAISE EXCEPTION 'A nota de entrada só é excluída pela tela de Notas, que estorna o estoque e os títulos.'
      USING ERRCODE = '42501';
  END IF;
  RETURN OLD;
END
$fn$;

DROP TRIGGER IF EXISTS zz_nota_entrada_so_pela_rpc ON public.notas_entrada;
CREATE TRIGGER zz_nota_entrada_so_pela_rpc
  BEFORE DELETE ON public.notas_entrada
  FOR EACH ROW EXECUTE FUNCTION public.trg_nota_entrada_so_pela_rpc();

CREATE OR REPLACE FUNCTION public.trg_nota_saida_so_pela_rpc()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_pilha text;
BEGIN
  GET DIAGNOSTICS v_pilha = PG_CONTEXT;
  IF public.fn_escrita_direta(v_pilha, current_user::text) THEN
    IF TG_OP = 'DELETE' AND coalesce(OLD.status, '') <> 'canceled' THEN
      RAISE EXCEPTION 'Só nota já cancelada pode ser excluída. Use "Cancelar nota" primeiro.'
        USING ERRCODE = '42501';
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status THEN
      RAISE EXCEPTION 'A situação da nota só muda pelo cancelamento, que estorna estoque e títulos.'
        USING ERRCODE = '42501';
    END IF;
  END IF;
  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END
$fn$;

DROP TRIGGER IF EXISTS zz_nota_saida_so_pela_rpc ON public.notas_saida;
CREATE TRIGGER zz_nota_saida_so_pela_rpc
  BEFORE UPDATE OR DELETE ON public.notas_saida
  FOR EACH ROW EXECUTE FUNCTION public.trg_nota_saida_so_pela_rpc();

-- Administrador da plataforma só com o segundo fator confirmado (o app já exige).
CREATE OR REPLACE FUNCTION auth_helpers.is_saas_admin()
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $function$
  SELECT coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
     AND EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'SAAS_ADMIN');
$function$;
