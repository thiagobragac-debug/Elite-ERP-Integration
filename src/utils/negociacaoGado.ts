import { decimal } from './format';
import { quantos } from '../lib/concordar';
import type { FormaNegociacao } from '../pages/Bovinocultura/PurchaseManagement/utils/purchaseRules';

/**
 * Forma de negociar o preço do gado (por @, por kg vivo, por cabeça ou valor fechado).
 * Compra e venda usam a mesma regra; a implementação mora em purchaseRules.
 */
export {
  FORMA_NEGOCIACAO_LABEL,
  PRECO_NEGOCIACAO_LABEL,
  precoArrobaEquivalente,
  valorPelaNegociacao,
  type FormaNegociacao,
} from '../pages/Bovinocultura/PurchaseManagement/utils/purchaseRules';

/** A conta do valor na unidade em que o preço foi combinado ("4.500 kg × R$ 11,50"). */
export function contaDaNegociacao(
  forma: FormaNegociacao,
  preco: number,
  base: { arrobas: number; pesoKg: number; cabecas: number }
): string {
  if (forma === 'TOTAL') {
    return 'Valor fechado do lote';
  }
  const volume =
    forma === 'KG'
      ? `${decimal(base.pesoKg, 0)} kg`
      : forma === 'CABECA'
        ? quantos(base.cabecas, 'cabeça', 'cabeças')
        : `${decimal(base.arrobas, 1)} @`;
  return `${volume} × R$ ${decimal(preco, 2)}`;
}
