-- ROM-15 (servidor): na transferência para fazenda própria com peso de chegada informado, cada animal vivo ganha uma
-- pesagem na data da chegada, com o peso total rateado pelo peso de embarque (sem base: partes iguais).
-- Sem isso o GMD seguinte parte do peso de antes do transporte. Troca de texto contada sobre a definição viva (md5 conferido).
DO $m$
DECLARE
  v_def text;
  v_ant text := $a$IF v_destino = 'TRANSFERENCIA' AND v_rom.fazenda_destino_id IS NOT NULL THEN
        UPDATE animais
        SET status = 'ATIVO',$a$;
  v_nov text := $a$IF v_destino = 'TRANSFERENCIA' AND v_rom.fazenda_destino_id IS NOT NULL THEN
        /*pct33-pesagem-chegada*/
        IF v_peso IS NOT NULL THEN
            INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
            SELECT v_auth_tenant, v_rom.fazenda_destino_id, b.id,
                   least(1500, greatest(5, round(v_peso * b.w / nullif(sum(b.w) OVER (), 0), 1))),
                   v_chegada, 'Pesagem de chegada — transferência'
              FROM (SELECT a.id,
                           CASE WHEN bool_or(coalesce(nullif(ra.peso_embarque, 0), nullif(a.peso_atual, 0)) IS NULL) OVER ()
                                THEN 1::numeric
                                ELSE coalesce(nullif(ra.peso_embarque, 0), nullif(a.peso_atual, 0)) END AS w
                      FROM animais a
                      LEFT JOIN romaneios_animais ra ON ra.romaneio_id = p_id AND ra.animal_id = a.id
                     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant
                       AND a.status = 'EM_TRANSITO' AND a.id <> ALL (v_mortos)) b;
        END IF;
        UPDATE animais
        SET status = 'ATIVO',$a$;
BEGIN
  v_def := pg_get_functiondef('public.conclude_romaneio(uuid,text,uuid,jsonb)'::regprocedure);
  IF md5(v_def) <> '0d87be8fb968134609e27b787735e010' THEN
    RAISE EXCEPTION 'conclude_romaneio mudou desde o ensaio do ROM-15: refazer a partir da definição viva';
  END IF;
  IF (length(v_def) - length(replace(v_def, v_ant, ''))) / length(v_ant) <> 1 THEN
    RAISE EXCEPTION 'trecho a trocar não é único em conclude_romaneio';
  END IF;
  EXECUTE replace(v_def, v_ant, v_nov);
END
$m$;

REVOKE ALL ON FUNCTION public.conclude_romaneio(uuid, text, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.conclude_romaneio(uuid, text, uuid, jsonb) TO authenticated;
