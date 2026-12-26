import { diaCurto, diasEntre, passoDaEgua, type EguaAcompanhada, type EguaPrenhe } from './haras';
import {
  detalheDoPrazo,
  linhasPendentes,
  quemEnvia,
  seloDoPrazo,
  type RegistrosDoHaras,
} from './harasRegistros';

export interface AvisoDoHaras {
  /** Muda quando o assunto fica mais urgente: aviso dispensado volta na fase seguinte. */
  id: string;
  type: 'alert' | 'warning' | 'info';
  title: string;
  description: string;
  time: string;
  acao: { rotulo: string; para: string };
}

const DIAS_DO_PRAZO = 30;
const DIAS_DO_PARTO = 15;
/** Parto que passou muito do previsto é falta de lançamento, não aviso de hoje. */
const ATRASO_DO_PARTO = 60;
const NOMES_NO_AVISO = 3;

const nomes = (lista: string[]) =>
  lista.length <= NOMES_NO_AVISO
    ? lista.join(', ')
    : `${lista.slice(0, NOMES_NO_AVISO).join(', ')} e mais ${lista.length - NOMES_NO_AVISO}`;

/** O que o sino diz do Haras: prazo da associação, parto chegando e as éguas do dia. */
export const avisosDoHaras = (
  dados: {
    registros: Pick<RegistrosDoHaras, 'pendencias' | 'regras'> | null;
    eguas: EguaAcompanhada[];
    prenhezes: Pick<EguaPrenhe, 'id' | 'nome' | 'parto_previsto'>[];
  },
  hoje: string
): AvisoDoHaras[] => {
  const avisos: AvisoDoHaras[] = [];

  for (const l of dados.registros ? linhasPendentes(dados.registros) : []) {
    const faltam = l.prazo ? diasEntre(hoje, l.prazo) : null;
    if (faltam === null || !l.prazo || faltam > DIAS_DO_PRAZO) {
      continue;
    }
    const fase = faltam < 0 ? 'vencido' : faltam <= 7 ? '7' : '30';
    const detalhe = detalheDoPrazo(l, hoje);
    avisos.push({
      id: `haras-prazo-${l.chave}-${fase}`,
      type: faltam <= 7 ? 'alert' : 'warning',
      title: `${l.titulo}: ${faltam < 0 ? 'prazo vencido' : 'prazo perto'}`,
      description: `${quemEnvia(l, hoje).principal} · ${l.associacao}, até ${diaCurto(l.prazo, hoje)} (${seloDoPrazo(l.prazo, hoje).texto.toLowerCase()}).${detalhe ? ` ${detalhe}.` : ''}`,
      time: 'Registros',
      acao: { rotulo: 'Abrir Registros', para: '/haras/registros' },
    });
  }

  for (const p of dados.prenhezes) {
    const faltam = p.parto_previsto ? diasEntre(hoje, p.parto_previsto) : null;
    if (
      faltam === null ||
      !p.parto_previsto ||
      faltam > DIAS_DO_PARTO ||
      faltam < -ATRASO_DO_PARTO
    ) {
      continue;
    }
    avisos.push({
      id: `haras-parto-${p.id}-${p.parto_previsto}${faltam < 0 ? '-passou' : ''}`,
      type: faltam < 0 ? 'alert' : 'warning',
      title: faltam < 0 ? 'Parto passou do previsto' : 'Parto próximo',
      description:
        faltam < 0
          ? `${p.nome}: era previsto para ${diaCurto(p.parto_previsto, hoje)}. Se já pariu, registre o nascimento.`
          : `${p.nome}: previsto para ${faltam === 0 ? 'hoje' : diaCurto(p.parto_previsto, hoje)}.`,
      time: 'Prenhezes',
      acao: { rotulo: 'Abrir Prenhezes', para: '/haras/reproducao?tab=PRENHEZES' },
    });
  }

  const deHoje = dados.eguas.filter((e) => e.ativa && passoDaEgua(e, hoje)?.paraHoje);
  if (deHoje.length > 0) {
    avisos.push({
      id: `haras-eguas-${hoje}-${deHoje.length}`,
      type: 'info',
      title: deHoje.length === 1 ? '1 égua para hoje' : `${deHoje.length} éguas para hoje`,
      description: `${nomes(deHoje.map((e) => e.nome))}.`,
      time: 'Acompanhamento',
      acao: { rotulo: 'Abrir Reprodução', para: '/haras/reproducao' },
    });
  }
  return avisos;
};
