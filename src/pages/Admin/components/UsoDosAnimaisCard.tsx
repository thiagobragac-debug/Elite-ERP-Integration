import '../../../components/Billing/cobranca.css';
import React from 'react';
import { Beef } from 'lucide-react';
import type { LinhaDeAnimais } from '../../../hooks/useLimiteAnimais';

const n = (v: number) => v.toLocaleString('pt-BR');

const leitura = (l: LinhaDeAnimais): { texto: string; cor: string; percentual: number | null } => {
  if (l.foraDoPlano) {
    return {
      texto: `${n(l.usados)} · o seu plano não inclui esta criação`,
      cor: '#dc2626',
      percentual: 100,
    };
  }
  if (l.limite <= 0) {
    return {
      texto: `${n(l.usados)} em uso · sem limite no seu plano`,
      cor: '#94a3b8',
      percentual: null,
    };
  }
  const base = `${n(l.usados)} de ${n(l.limite)}`;
  const percentual = Math.min(100, Math.round(l.fracao * 100));
  if (l.fracao >= 1) {
    return { texto: `${base} · limite atingido`, cor: '#dc2626', percentual };
  }
  return l.fracao >= 0.9
    ? { texto: `${base} · perto do limite`, cor: '#d97706', percentual }
    : { texto: base, cor: '#059669', percentual };
};

/** Uso × limite de cada criação. Com uma só, o cartão "Animais" do topo já diz tudo e o bloco não aparece. */
export const UsoDosAnimaisCard: React.FC<{ linhas: LinhaDeAnimais[] }> = ({ linhas }) => {
  if (linhas.length < 2) {
    return null;
  }
  const alerta = linhas.some((l) => l.fracao >= 0.9);
  return (
    <section aria-label="Uso de animais no plano" className="uso-plano">
      <div className="uso-plano-topo">
        <Beef size={20} aria-hidden />
        <div>
          <h3>Animais no seu plano</h3>
          <p>
            {alerta
              ? 'Cada criação tem o seu limite: a que enche não bloqueia as outras. Nascimento é sempre aceito.'
              : 'Quanto do seu plano você já usa em cada criação.'}
          </p>
        </div>
      </div>
      <ul>
        {linhas.map((l) => {
          const { texto, cor, percentual } = leitura(l);
          return (
            <li key={l.criacao}>
              <div className="uso-plano-linha">
                <span>{l.nome}</span>
                <span>{texto}</span>
              </div>
              {percentual !== null && (
                <div
                  role="progressbar"
                  aria-label={l.nome}
                  aria-valuenow={percentual}
                  aria-valuemin={0}
                  aria-valuemax={100}
                  className="uso-plano-barra"
                >
                  <div style={{ width: `${percentual}%`, background: cor }} />
                </div>
              )}
            </li>
          );
        })}
      </ul>
    </section>
  );
};
