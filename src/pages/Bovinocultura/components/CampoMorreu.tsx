import React, { useState } from 'react';
import { Link } from 'react-router-dom';
import toast from 'react-hot-toast';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { MaisDados } from '../../../components/Campo/MaisDados';
import { nomeDoDia } from '../../../lib/campoMemoria';
import { PeDoCampo } from '../../../components/Campo/MolduraDoCampo';
import {
  enfileirarOuExecutar,
  novaChave,
  type BaixaPayload,
} from '../../../lib/offlineJobHandlers';
import { CAUSAS_MORTE } from '../../../utils/animalUtils';
import { hojeBrasilia } from '../../../utils/date';
import { quantia } from '../../../utils/format';
import { DiaDoServico } from '../../Fleet/components/DiaDoServico';

interface Props {
  tenantId: string;
  animal: { id: string; brinco?: string; data_nascimento?: string | null };
  onFeito: () => void;
  /** Tela larga: a ficha do animal, à esquerda. */
  children?: React.ReactNode;
}

const PESO_MAXIMO_KG = 1500;
const dataBR = (iso: string) => iso.slice(0, 10).split('-').reverse().join('/');

/** Morreu: a causa num toque. Data, peso, indenização e observação ficam na linha que resume o resto. */
export const CampoMorreu: React.FC<Props> = ({ tenantId, animal, onFeito, children }) => {
  const [chave] = useState(novaChave);
  const [causa, setCausa] = useState('');
  const [data, setData] = useState(hojeBrasilia());
  const [peso, setPeso] = useState('');
  const [valor, setValor] = useState('');
  const [documento, setDocumento] = useState('');
  const [observacao, setObservacao] = useState('');
  const [salvando, setSalvando] = useState(false);

  const erro = (): string | null => {
    if (!causa) {
      return 'Escolha a causa.';
    }
    if (!data || data > hojeBrasilia()) {
      return 'A data não pode ser futura.';
    }
    if (animal.data_nascimento && data < animal.data_nascimento.slice(0, 10)) {
      return `A data não pode ser antes do nascimento (${dataBR(animal.data_nascimento)}).`;
    }
    // a mesma faixa do servidor; sem sinal, a recusa só apareceria depois
    if (peso !== '' && !(Number(peso) > 0 && Number(peso) <= PESO_MAXIMO_KG)) {
      return `O peso precisa ficar entre 1 e ${quantia(PESO_MAXIMO_KG)} kg.`;
    }
    if (Number(valor) < 0) {
      return 'A indenização não pode ser negativa.';
    }
    if (Number(valor) > 0 && documento.trim().length < 3) {
      return 'Para registrar a indenização, informe o número do laudo ou do B.O.';
    }
    return null;
  };

  const salvar = async () => {
    const problema = erro();
    if (problema) {
      toast.error(problema);
      return;
    }
    setSalvando(true);
    try {
      const payload: BaixaPayload = {
        chave,
        tenantId,
        animalIds: [animal.id],
        tipo: 'MORTE',
        data,
        motivo: observacao.trim() || null,
        causa,
        pesoKg: Number(peso) > 0 ? Number(peso) : null,
        valor: valor === '' ? null : Number(valor),
        documento: documento.trim() || null,
      };
      const r = await enfileirarOuExecutar('baixar_animais', {
        tenantId,
        chave,
        label: `Baixa (Morte) · ${animal.brinco ?? '1 animal'} · ${dataBR(data)}`,
        payload,
      });
      toast.success(
        r === 'queued'
          ? 'Guardado neste aparelho: será enviado quando houver sinal.'
          : `Morte do animal ${animal.brinco ?? ''} registrada.`.replace('  ', ' ')
      );
      onFeito();
    } catch (e: any) {
      toast.error(e?.message ?? 'Não foi possível registrar.', { duration: 9000 });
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
        <div role="group" aria-label="Causa">
          <div className="tauze-label">Causa</div>
          <div className="campo-opcoes">
            {CAUSAS_MORTE.map((c) => (
              <button key={c} type="button" aria-pressed={causa === c} onClick={() => setCausa(c)}>
                {c}
              </button>
            ))}
          </div>
        </div>
        <MaisDados
          resumo={[
            nomeDoDia(data),
            Number(peso) > 0 && `${quantia(Number(peso))} kg`,
            Number(valor) > 0 && 'com indenização',
            observacao.trim() && 'com observação',
          ]
            .filter(Boolean)
            .join(', ')}
        >
          <DiaDoServico valor={data} onChange={setData} />
          <label>
            Peso estimado (kg)
            <CampoNumero
              casas={1}
              className="tauze-input"
              value={peso}
              onChange={(e) => setPeso(e.target.value)}
            />
          </label>
          <div className="campo-dois">
            <label>
              Indenização (R$)
              <CampoNumero
                casas={2}
                className="tauze-input"
                value={valor}
                onChange={(e) => setValor(e.target.value)}
              />
            </label>
            <label>
              Nº do laudo ou B.O.
              <input
                className="tauze-input"
                value={documento}
                onChange={(e) => setDocumento(e.target.value)}
              />
            </label>
          </div>
          <label>
            Observação
            <input
              className="tauze-input"
              value={observacao}
              onChange={(e) => setObservacao(e.target.value)}
            />
          </label>
          <Link className="campo-link" to="/rebanho/animal">
            Foi roubo, abate ou doação? Registre na tela Animais
          </Link>
        </MaisDados>
      </div>
      <PeDoCampo>
        <button type="submit" className="primary-btn" disabled={salvando}>
          {salvando ? 'Salvando…' : 'Registrar morte'}
        </button>
      </PeDoCampo>
    </form>
  );
};
