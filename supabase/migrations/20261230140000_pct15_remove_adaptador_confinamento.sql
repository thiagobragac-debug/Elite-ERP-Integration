-- PCT-15 (adiado): remove o adaptador da assinatura antiga (11 argumentos) de encerrar_ciclo_confinamento.
-- O front já chama só a assinatura nova (7 argumentos, números calculados no servidor).
DROP FUNCTION IF EXISTS public.encerrar_ciclo_confinamento(uuid, uuid, date, numeric, text, numeric, integer, numeric, numeric, text, boolean);
