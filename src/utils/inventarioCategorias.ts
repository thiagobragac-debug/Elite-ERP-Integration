import { concordar } from '../lib/concordar';
/** Escopo "sem filtro" do inventário físico. */
export const CATEGORIA_TODOS_OS_ITENS = 'Todos os Itens';

/**
 * Rótulos fixos que o formulário de inventário oferecia antes de ler as categorias do cadastro.
 * Nenhum deles (fora "Combustíveis") é nome de categoria real, então a contagem abria vazia.
 * Inventários ainda abertos com esses rótulos passam a enxergar as categorias equivalentes.
 */
const ROTULOS_ANTIGOS: Record<string, string[]> = {
  'Insumos (Sementes/Adubos)': ['Sementes', 'Fertilizantes', 'Defensivos'],
  'Veterinária (Medicamentos)': ['Medicamentos', 'Vacinas'],
  'Nutrição (Rações/Suplementos)': ['Rações', 'Suplementos'],
  'Peças & Oficina': ['Peças'],
};

const normaliza = (texto?: string | null) => (texto || '').trim().toLowerCase();

/**
 * Diz se um produto da categoria `categoriaDoProduto` entra num inventário cujo escopo é
 * `categoriaDoInventario`. Sem escopo (ou "Todos os Itens"), entra tudo.
 */
export function categoriaEntraNoInventario(
  categoriaDoInventario?: string | null,
  categoriaDoProduto?: string | null
): boolean {
  if (!categoriaDoInventario || categoriaDoInventario === CATEGORIA_TODOS_OS_ITENS) {
    return true;
  }
  const aceitas = ROTULOS_ANTIGOS[categoriaDoInventario] || [categoriaDoInventario];
  const alvo = normaliza(categoriaDoProduto);
  return aceitas.some((nome) => normaliza(nome) === alvo);
}

interface ContagemInformada {
  quantidade: string;
  confirmado_zero: boolean;
}

/**
 * Valida a contagem antes de finalizar o inventário. Devolve a mensagem do problema ou null.
 * Um inventário sem nenhum item contado não pode ser concluído: ele gravava 100% de acuracidade.
 */
export function validarContagem(
  itens: { key: string; nome: string }[],
  contagens: Record<string, ContagemInformada | undefined>
): string | null {
  if (itens.length === 0) {
    return 'Não há nenhum item para contar. Inclua os itens encontrados no depósito pelo botão "+" antes de finalizar.';
  }
  const pendentes = itens.filter((item) => {
    const c = contagens[item.key];
    return !c || (c.quantidade === '' && !c.confirmado_zero);
  });
  if (pendentes.length > 0) {
    return concordar(
      `Você possui ${pendentes.length} item(ns) pendentes. Preencha a quantidade ou marque "Estoque zero".`
    );
  }
  const invalido = itens.find((item) => {
    const c = contagens[item.key];
    if (!c || c.confirmado_zero || c.quantidade === '') {
      return false;
    }
    const n = Number(c.quantidade);
    return !Number.isFinite(n) || n < 0;
  });
  if (invalido) {
    return `Quantidade inválida em "${invalido.nome}": informe um número igual ou maior que zero.`;
  }
  return null;
}
