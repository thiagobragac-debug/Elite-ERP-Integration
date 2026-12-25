import { limiteDaEspecie } from '../constants/telasPorEspecie';
import { ESPECIE_DO_CADASTRO } from '../constants/especies';

/** Uma opção da pergunta "O que você cria?", como `especies_para_escolher` devolve. */
export interface EspecieParaEscolher {
  id: string;
  nome: string;
  em_teste: boolean;
  /** Vazio no primeiro acesso: a conta ainda não existe, então não há plano para conferir. */
  incluida: boolean | null;
}

/** Fazenda sem resposta é de gado, como o banco grava. */
export const especiesDaFazenda = (gravadas?: unknown): string[] =>
  Array.isArray(gravadas) && gravadas.length > 0
    ? gravadas.map(String)
    : [ESPECIE_DO_CADASTRO.especie_id];

/** Com uma opção só não há o que perguntar. */
export const temOQuePerguntar = (opcoes: EspecieParaEscolher[]): boolean => opcoes.length > 1;

export const alternarEspecie = (marcadas: string[], id: string): string[] =>
  marcadas.includes(id) ? marcadas.filter((e) => e !== id) : [...marcadas, id];

/**
 * O que vai para o banco. Sem pergunta na tela, nada: a fazenda fica como está. O que a fazenda já tinha e não é
 * mais oferecido continua na lista, porque a pessoa não viu que ia tirar.
 */
export const especiesParaGravar = (
  opcoes: EspecieParaEscolher[],
  marcadas: string[]
): string[] | undefined => (temOQuePerguntar(opcoes) ? marcadas : undefined);

/** Criação já paga que nenhuma fazenda marcou: sem isso ela não aparece no Rebanho, e o cliente acha que falhou. */
export const faltaMarcarCriacao = (criacao: unknown, fazendas: unknown[] = []): boolean =>
  !!criacao &&
  !fazendas.some((gravadas) =>
    especiesDaFazenda(gravadas).some((id) => limiteDaEspecie(id) === criacao)
  );
