import React, { useState } from 'react';

/**
 * O que já vem preenchido fica numa linha só ("Hoje, sem ajuda") e abre com "Mudar". `abrir` mostra os campos
 * sozinho quando falta algo que só a pessoa sabe; depois de aberto, quem fecha é ela.
 */
export const MaisDados: React.FC<{
  resumo: string;
  abrir?: boolean;
  children: React.ReactNode;
}> = ({ resumo, abrir = false, children }) => {
  const [aberto, setAberto] = useState(abrir);
  const [pedido, setPedido] = useState(abrir);
  if (abrir !== pedido) {
    setPedido(abrir);
    if (abrir) {
      setAberto(true);
    }
  }
  return (
    <details
      className="campo-mais-dados"
      open={aberto}
      onToggle={(e) => setAberto(e.currentTarget.open)}
    >
      <summary>
        <span>{resumo}</span>
        <strong>{aberto ? 'Fechar' : 'Mudar'}</strong>
      </summary>
      <div className="campo-mais-campos">{children}</div>
    </details>
  );
};
