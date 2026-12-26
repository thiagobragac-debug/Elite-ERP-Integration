import { pesagemMinKg } from '../../../constants/especies';

/**
 * SAN-21: lógica pura da "Sessão de curral" (leitura de brinco em sequência).
 * Fica fora do componente para ser testada sem tela.
 */
export interface AnimalLido {
  id: string;
  brinco: string;
  categoria?: string | null;
  lote?: string | null;
  peso_atual?: number | null;
  fazenda_id?: string | null;
  especie_id?: string | null;
  /** Peso digitado agora no tronco (kg), opcional. */
  peso?: string;
}

export interface ManejoDaSessao {
  chave: string;
  tipo: string;
  titulo: string;
  produto: string;
  produto_id: string | null;
  dose: string;
  via_aplicacao: string;
}

type ResultadoLeitura =
  | { tipo: 'ok'; lidos: AnimalLido[] }
  | { tipo: 'repetido'; brinco: string }
  | { tipo: 'vazio' };

/** Tira quebra de linha e pontas do que o bastão ou o teclado entrega; a busca aceita com ou sem espaços. */
export const normalizaLeitura = (bruto: string): string => bruto.replace(/\s+/g, ' ').trim();

/** Soma o animal à lista da sessão, recusando repetido (mesmo id). */
export function registraLeitura(lidos: AnimalLido[], animal: AnimalLido): ResultadoLeitura {
  if (!animal?.id) {
    return { tipo: 'vazio' };
  }
  if (lidos.some((a) => a.id === animal.id)) {
    return { tipo: 'repetido', brinco: animal.brinco };
  }
  return { tipo: 'ok', lidos: [...lidos, animal] };
}

export const desfazLeitura = (lidos: AnimalLido[], id: string): AnimalLido[] =>
  lidos.filter((a) => a.id !== id);

/**
 * Um item por manejo da sessão: com mais de um animal vai UMA linha de sanidade com `animal_ids`
 * (SAN-13); com um só, o formato individual. `novoUuid` entra por parâmetro para o teste ser estável.
 */
export function montaItensDaSessao(
  manejos: ManejoDaSessao[],
  lidos: AnimalLido[],
  dataManejo: string,
  responsavel: string,
  novoUuid: () => string
): Array<Record<string, unknown>> {
  if (lidos.length === 0) {
    return [];
  }
  return manejos
    .filter((m) => m.titulo.trim() !== '')
    .map((m) => {
      const base: Record<string, unknown> = {
        tipo: m.tipo,
        titulo: m.titulo.trim(),
        produto: m.produto || m.titulo.trim(),
        produto_id: m.produto_id,
        dose: m.dose || null,
        via_aplicacao: m.via_aplicacao || null,
        data_manejo: dataManejo,
        aplicador: responsavel || null,
        observacao: 'Sessão de curral',
        status: 'REALIZADO',
        client_uuid: novoUuid(),
      };
      return lidos.length === 1
        ? { ...base, animal_id: lidos[0].id }
        : { ...base, animal_ids: lidos.map((a) => a.id) };
    });
}

/** Pesagens digitadas no tronco (só quem teve peso informado e válido). */
export function montaPesagensDaSessao(
  lidos: AnimalLido[],
  tenantId: string,
  fazendaId: string | null,
  dataPesagem: string
): Array<{
  tenant_id: string;
  fazenda_id: string | null;
  animal_id: string;
  peso: number;
  data_pesagem: string;
  observacao: string;
}> {
  return lidos
    .map((a) => ({ a, p: parseFloat(String(a.peso ?? '').replace(',', '.')) }))
    .filter(({ a, p }) => !Number.isNaN(p) && p >= pesagemMinKg(a.especie_id) && p <= 1500)
    .map(({ a, p }) => ({
      tenant_id: tenantId,
      fazenda_id: a.fazenda_id ?? fazendaId,
      animal_id: a.id,
      peso: p,
      data_pesagem: dataPesagem,
      observacao: 'Sessão de curral',
    }));
}
