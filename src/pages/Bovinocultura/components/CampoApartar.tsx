import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { PeDoCampo } from '../../../components/Campo/MolduraDoCampo';
import { MudancaParcial, mudarDeLote } from '../../../lib/apartarCampo';
import { concordar } from '../../../lib/concordar';
import { hojeBrasilia } from '../../../utils/date';

interface Props {
  tenantId: string;
  animais: { id: string; lote_id?: string | null }[];
  lotes: { id: string; nome: string }[];
  onFeito: () => void;
  /** Parte foi e o servidor recusou o resto: quem já mudou sai dos escolhidos. */
  onParte: (movidos: string[]) => void;
  /** Tela larga: quem foi escolhido, à esquerda. */
  children?: React.ReactNode;
}

/** Mudar de lote: os animais escolhidos vão para outro lote (mesmas funções e fila das telas de lote). */
export const CampoApartar: React.FC<Props> = ({
  tenantId,
  animais,
  lotes,
  onFeito,
  onParte,
  children,
}) => {
  const [destinoId, setDestinoId] = useState('');
  const [salvando, setSalvando] = useState(false);

  const destino = lotes.find((l) => l.id === destinoId);

  const salvar = async () => {
    if (!destino) {
      toast.error('Escolha o lote.');
      return;
    }
    setSalvando(true);
    try {
      const r = await mudarDeLote({
        tenantId,
        animais,
        destino,
        data: hojeBrasilia(),
        motivo: 'Apartação no Campo',
      });
      if (r === 'nada') {
        toast.error('Os animais escolhidos já estão nesse lote.');
        return;
      }
      toast.success(
        r === 'queued'
          ? 'Guardado neste aparelho: será enviado quando houver sinal.'
          : concordar(`${animais.length} animal(is) em ${destino.nome}.`)
      );
      onFeito();
    } catch (e: any) {
      toast.error(e?.message ?? 'Não foi possível mudar de lote.', { duration: 9000 });
      if (e instanceof MudancaParcial) {
        onParte(e.movidos);
      }
    } finally {
      setSalvando(false);
    }
  };

  return (
    <form
      className="campo-form campo-painel"
      onSubmit={(e) => {
        e.preventDefault();
        void salvar();
      }}
    >
      {children}
      <div className="campo-acao">
        <div role="group" aria-label="Para qual lote?">
          <div className="tauze-label">Para qual lote?</div>
          <div className="campo-opcoes">
            {lotes.map((l) => {
              const jaEstao = animais.every((a) => a.lote_id === l.id);
              return (
                <button
                  key={l.id}
                  type="button"
                  aria-pressed={destinoId === l.id}
                  disabled={jaEstao}
                  onClick={() => setDestinoId(l.id)}
                >
                  {l.nome}
                  {jaEstao && <small>já {animais.length === 1 ? 'está' : 'estão'} aqui</small>}
                </button>
              );
            })}
          </div>
        </div>
      </div>
      <PeDoCampo>
        <button type="submit" className="primary-btn" disabled={salvando}>
          {salvando
            ? 'Salvando…'
            : concordar(
                `Mudar ${animais.length} animal(is)${destino ? ` para ${destino.nome}` : ''}`
              )}
        </button>
      </PeDoCampo>
    </form>
  );
};
