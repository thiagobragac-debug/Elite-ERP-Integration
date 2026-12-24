import { concordar } from '../../../lib/concordar';
/** Ressalvas sobre o ganho médio diário mostrado no painel de pesagens; '' quando não há. */
export function avisoGmd(data: { gmdComEntrada?: unknown; gmdDescartados?: unknown }): string {
  const comEntrada = Number(data.gmdComEntrada) || 0;
  const descartados = Number(data.gmdDescartados) || 0;
  return [
    comEntrada > 0 &&
      concordar(
        `Em ${comEntrada} animal(is) o ganho parte da pesagem de entrada e inclui a recuperação da quebra de viagem.`
      ),
    descartados > 0 &&
      concordar(`${descartados} animal(is) fora da média por variação acima de 3 kg/dia.`),
  ]
    .filter(Boolean)
    .join(' ');
}
