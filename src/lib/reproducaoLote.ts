import { supabase } from './supabase';
import { matrizQueBarrou } from '../utils/reproducao';

/** Evento do lote; `brinco` é só para a mensagem de erro e não vai ao servidor. */
export type EventoDoLote = Record<string, unknown> & { animal_id: string; brinco?: string };

interface ConfirmarOpcoes {
  title: string;
  description: string;
  confirmText: string;
}

export interface OpcoesDoLote {
  insertPayload: unknown;
  /** Mesma tentativa (mesmo conteúdo) reenvia a mesma chave: o servidor não grava duas vezes. */
  chaveDaTentativa: (conteudo: string) => string;
  podeForcar: boolean;
  confirmar: (opcoes: ConfirmarOpcoes) => Promise<boolean>;
}

const funcaoAusente = (error: { code?: string } | null) =>
  error?.code === 'PGRST202' || error?.code === '42883';

async function enviar(eventos: EventoDoLote[], opcoes: OpcoesDoLote) {
  const payload = eventos.map(({ brinco: _brinco, ...evento }) => evento);
  const args = { p_eventos: payload, p_insert_payload: opcoes.insertPayload };
  const comChave = await (supabase as any).rpc('register_reproduction_events_batch_idem', {
    p_chave: opcoes.chaveDaTentativa(JSON.stringify(payload)),
    ...args,
  });
  // Banco sem a migration da idempotência: segue pelo lote simples.
  if (funcaoAusente(comChave.error)) {
    return (await (supabase as any).rpc('register_reproduction_events_batch', args)).error;
  }
  return comChave.error;
}

/**
 * BOV-B-02: grava o lote (tudo ou nada). Quando uma matriz barra, pergunta se força (só quem aprova)
 * ou se retira a matriz e salva as demais. Devolve quantas foram gravadas.
 */
export async function salvarLoteReprodutivo(
  eventos: EventoDoLote[],
  opcoes: OpcoesDoLote
): Promise<number> {
  let restantes = eventos;
  for (;;) {
    const error = await enviar(restantes, opcoes);
    if (!error) {
      return restantes.length;
    }
    const mensagem = String(error.message ?? '');
    const brinco = matrizQueBarrou(mensagem);
    const barrada = brinco ? restantes.find((e) => e.brinco === brinco) : undefined;
    if (!barrada) {
      throw error;
    }
    if (mensagem.includes('lançar forçado') && opcoes.podeForcar && !barrada.forcar) {
      const forcar = await opcoes.confirmar({
        title: 'Lançar fora da regra?',
        description: `${mensagem}\n\nVocê tem permissão de aprovação. Confira o brinco e a data antes de forçar.`,
        confirmText: 'Lançar mesmo assim',
      });
      if (forcar) {
        restantes = restantes.map((e) => (e === barrada ? { ...e, forcar: true } : e));
        continue;
      }
    }
    if (restantes.length === 1) {
      throw error;
    }
    const retirar = await opcoes.confirmar({
      title: `Retirar a matriz ${brinco}?`,
      description: `${mensagem}\n\nNada foi gravado. Retirar esta matriz e salvar as outras ${restantes.length - 1}?`,
      confirmText: 'Retirar e salvar as demais',
    });
    if (!retirar) {
      throw error;
    }
    restantes = restantes.filter((e) => e !== barrada);
  }
}
