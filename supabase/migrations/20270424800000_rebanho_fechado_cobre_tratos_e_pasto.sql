-- C-07: o fechamento do rebanho passa a travar também tratos e manejos de pasto do mês fechado.
DROP TRIGGER IF EXISTS trg_rebanho_periodo_tratos ON public.tratos;
CREATE TRIGGER trg_rebanho_periodo_tratos
  BEFORE INSERT OR UPDATE OR DELETE ON public.tratos
  FOR EACH ROW EXECUTE FUNCTION public.fn_rebanho_periodo_aberto('data');

DROP TRIGGER IF EXISTS trg_rebanho_periodo_pasto_manejos ON public.pasto_manejos;
CREATE TRIGGER trg_rebanho_periodo_pasto_manejos
  BEFORE INSERT OR UPDATE OR DELETE ON public.pasto_manejos
  FOR EACH ROW EXECUTE FUNCTION public.fn_rebanho_periodo_aberto('data_manejo');
