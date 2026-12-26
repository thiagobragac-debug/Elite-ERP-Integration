import React from 'react';
import {
  idadeEmTexto,
  nomeDoPapel,
  papelDoCavalo,
  SITUACAO_DA_EGUA,
  type PapelNoPlantel,
} from '../../utils/haras';
import { calculateIdadeMeses, statusDoAnimal, statusRotulo } from '../../utils/animalUtils';
import type { PaiOuMae } from './usePlantel';

export const TOM_DO_PAPEL: Record<PapelNoPlantel, string> = {
  garanhao: 'info',
  doadora: 'active',
  matriz: 'active',
  receptora: 'neutral',
  potro: 'neutral',
  lida: 'neutral',
  outro: 'neutral',
};

/* eslint-disable @typescript-eslint/no-explicit-any */
export const papelDaLinha = (a: any): PapelNoPlantel =>
  a.haras_papel_atual ?? papelDoCavalo(a, calculateIdadeMeses(a.data_nascimento));

const registroDaLinha = (a: any): { texto: string; tom: string } => {
  if (a.registro_associacao) {
    return { texto: a.registro_associacao, tom: 'active' };
  }
  // a receptora só carrega o embrião e a Lida não vai a registro
  return ['receptora', 'lida'].includes(papelDaLinha(a))
    ? { texto: 'Não precisa', tom: 'neutral' }
    : { texto: 'Sem registro', tom: 'warning' };
};

const situacaoDaLinha = (a: any): { texto: string; tom: string } | null => {
  if (statusDoAnimal(a.status) !== 'ATIVO') {
    return { texto: statusRotulo(a.status), tom: 'warning' };
  }
  if (a.sexo === 'F' && SITUACAO_DA_EGUA[a.situacao_reprodutiva]) {
    return SITUACAO_DA_EGUA[a.situacao_reprodutiva];
  }
  return a.responsavel ? { texto: `Peão: ${a.responsavel}`, tom: 'neutral' } : null;
};

export const paisEmTexto = (pais?: { P?: PaiOuMae; M?: PaiOuMae }): string =>
  pais?.P?.nome || pais?.M?.nome
    ? `${pais.P?.nome || 'Não informado'} × ${pais.M?.nome || 'Não informada'}`
    : 'Não informado';

const Selo: React.FC<{ texto: string; tom: string }> = ({ texto, tom }) => (
  <span className={`status-pill selo-do-haras ${tom}`}>{texto}</span>
);

export const colunasDoPlantel = (pais?: Map<string, { P?: PaiOuMae; M?: PaiOuMae }>) => [
  {
    header: 'Animal',
    sortKey: 'brinco',
    align: 'left' as const,
    accessor: (a: any) => (
      <div className="haras-celula">
        <strong>{a.nome || a.brinco}</strong>
        <span className="sub-meta">
          {[a.raca, a.pelagem, a.nome && a.brinco !== a.nome && a.brinco]
            .filter(Boolean)
            .join(' · ')}
        </span>
      </div>
    ),
  },
  {
    header: 'Função',
    align: 'left' as const,
    accessor: (a: any) => {
      const papel = papelDaLinha(a);
      return <Selo texto={nomeDoPapel(papel, a.sexo)} tom={TOM_DO_PAPEL[papel]} />;
    },
  },
  {
    header: 'Pai e mãe',
    align: 'left' as const,
    accessor: (a: any) => paisEmTexto(pais?.get(a.id)),
  },
  {
    header: 'Idade',
    sortKey: 'idade',
    align: 'left' as const,
    accessor: (a: any) =>
      a.data_nascimento
        ? `${idadeEmTexto(calculateIdadeMeses(a.data_nascimento))}${a.data_nascimento_estimada ? ' (estimada)' : ''}`
        : 'Não informada',
  },
  {
    header: 'Registro',
    align: 'left' as const,
    accessor: (a: any) => <Selo {...registroDaLinha(a)} />,
  },
  {
    header: 'Situação',
    align: 'left' as const,
    accessor: (a: any) => {
      const s = situacaoDaLinha(a);
      return s ? <Selo {...s} /> : <Selo texto="Ativo" tom="neutral" />;
    },
  },
];

/** Colunas da exportação do Plantel: as da tela, mais o que o haras costuma pedir. */
export const linhaDoPlantel = (a: any, pais?: { P?: PaiOuMae; M?: PaiOuMae }) => ({
  Nome: a.nome || a.brinco,
  Identificacao: a.brinco,
  Chip: a.brinco_eletronico || '',
  Funcao: nomeDoPapel(papelDaLinha(a), a.sexo),
  Raca: a.raca,
  Pelagem: a.pelagem || '',
  Sexo: a.sexo === 'M' ? 'Macho' : 'Fêmea',
  Nascimento: a.data_nascimento || 'N/I',
  Pai: pais?.P?.nome || '',
  Mae: pais?.M?.nome || '',
  Registro: a.registro_associacao || '',
  Dono: a.haras_dono || '',
  Situacao: situacaoDaLinha(a)?.texto ?? 'Ativo',
});
