import { Fuel, Syringe, Tractor, Wheat } from 'lucide-react';
import type { IdTarefaDoCampo } from '../../constants/tarefasDoCampo';
import {
  IconeBalancaGado,
  IconeBezerro,
  IconeCocho,
  IconeMoverPasto,
  IconeObito,
  IconePorteira,
} from '../../pages/Bovinocultura/components/IconesCampo';

export const ICONES_DAS_TAREFAS: Record<IdTarefaDoCampo, React.ComponentType<{ size?: number }>> = {
  pesar: IconeBalancaGado,
  tratar: Syringe,
  apartar: IconePorteira,
  mover: IconeMoverPasto,
  nasceu: IconeBezerro,
  morreu: IconeObito,
  trato: Wheat,
  cocho: IconeCocho,
  abastecer: Fuel,
  maquina: Tractor,
};
