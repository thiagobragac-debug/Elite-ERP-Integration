import React from 'react';
import { CloudOff } from 'lucide-react';
import { EmptyState } from './EmptyState';

interface Props {
  /** O que não carregou, com artigo: "os animais", "as dietas". */
  oQue: string;
  aoTentar: () => void;
}

/** Consulta que falhou não é cadastro vazio: diz que os dados continuam lá e oferece tentar de novo. */
export const FalhaAoCarregar: React.FC<Props> = ({ oQue, aoTentar }) => (
  <EmptyState
    title={`Não foi possível carregar ${oQue}`}
    description="O servidor demorou ou a conexão caiu. Seus dados não foram apagados."
    actionLabel="Tentar de novo"
    onAction={aoTentar}
    icon={CloudOff}
  />
);
