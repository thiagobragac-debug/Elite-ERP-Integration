import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { registrarPartoCampo } from '../../../lib/partoCampo';
import { hojeBrasilia } from '../../../utils/date';
import { erroDasCrias, novaCria, type CriaParto } from './CriasDoParto';

interface Props {
  tenantId: string;
  fazendaPadrao: string | null;
  mae: { id: string; brinco?: string; fazenda_id?: string | null };
  onTrocarMae: () => void;
  onFeito: () => void;
}

/** Rótulo em cima do campo: ao lado, no celular, o campo ficava espremido. */
const rotulo: React.CSSProperties = {
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'stretch',
  gap: 6,
};

/** O sexo começa sem marcar: marcado por padrão, na pressa toda cria sairia macho. */
const criaSemSexo = (): CriaParto => ({ ...novaCria(), sexo: '' as CriaParto['sexo'] });

const campo: React.CSSProperties = { fontSize: 16, minHeight: 48, width: '100%' };

/** Botões lado a lado, grandes o bastante para o polegar. */
const Escolha: React.FC<{
  titulo: string;
  valor: string;
  opcoes: [string, string][];
  onChange: (v: string) => void;
}> = ({ titulo, valor, opcoes, onChange }) => (
  <div role="group" aria-label={titulo}>
    <div className="tauze-label">{titulo}</div>
    <div style={{ display: 'flex', gap: 8 }}>
      {opcoes.map(([v, texto]) => (
        <button
          key={v}
          type="button"
          aria-pressed={valor === v}
          onClick={() => onChange(v)}
          style={{
            flex: 1,
            minHeight: 52,
            borderRadius: 12,
            fontSize: 16,
            fontWeight: 700,
            cursor: 'pointer',
            color: valor === v ? '#fff' : 'inherit',
            background: valor === v ? 'hsl(var(--brand))' : 'transparent',
            border: '1px solid hsl(var(--border))',
          }}
        >
          {texto}
        </button>
      ))}
    </div>
  </div>
);

/** Nasceu (REP-01): registra o PARTO na matriz e já cadastra a cria, num passo só. Funciona sem sinal. */
export const CampoNasceu: React.FC<Props> = ({
  tenantId,
  fazendaPadrao,
  mae,
  onTrocarMae,
  onFeito,
}) => {
  const [data, setData] = useState(hojeBrasilia());
  const [comAjuda, setComAjuda] = useState(false);
  const [crias, setCrias] = useState<CriaParto[]>([criaSemSexo()]);
  const [salvando, setSalvando] = useState(false);
  const [chave] = useState(() => `repro:campo:${crypto.randomUUID()}`);

  const mudar = (i: number, patch: Partial<CriaParto>) =>
    setCrias((p) => p.map((c, k) => (k === i ? { ...c, ...patch } : c)));

  const salvar = async () => {
    if (!data || data > hojeBrasilia()) {
      toast.error('A data do nascimento não pode ser futura.');
      return;
    }
    if (crias.some((c) => c.vivo && !c.sexo)) {
      toast.error('Marque se a cria é macho ou fêmea.');
      return;
    }
    const erro = erroDasCrias(crias);
    if (erro) {
      toast.error(erro);
      return;
    }
    setSalvando(true);
    try {
      const r = await registrarPartoCampo({
        tenantId,
        fazendaId: mae.fazenda_id || fazendaPadrao,
        mae,
        data,
        crias,
        comAjuda,
        chave,
      });
      toast.success(
        r === 'queued'
          ? 'Guardado neste aparelho: será enviado quando houver sinal.'
          : crias.some((c) => c.vivo)
            ? 'Parto registrado e cria cadastrada.'
            : 'Parto registrado.'
      );
      onFeito();
    } catch (e: any) {
      toast.error(e?.message ?? 'Não foi possível registrar.', { duration: 9000 });
    } finally {
      setSalvando(false);
    }
  };

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
      <div
        style={{ display: 'flex', alignItems: 'center', gap: 12, fontSize: 18, fontWeight: 800 }}
      >
        Matriz {mae.brinco ?? '—'}
        <button
          type="button"
          onClick={onTrocarMae}
          style={{
            background: 'none',
            border: 'none',
            color: 'hsl(var(--brand))',
            fontWeight: 700,
            minHeight: 44,
            cursor: 'pointer',
          }}
        >
          Trocar
        </button>
      </div>
      <label className="tauze-label" style={rotulo}>
        Data do nascimento
        <input
          className="tauze-input"
          style={campo}
          type="date"
          max={hojeBrasilia()}
          value={data}
          onChange={(e) => setData(e.target.value)}
        />
      </label>
      {crias.map((c, i) => (
        <div
          // a cria não tem id antes de gravar; a lista só cresce ou perde a última
          key={`cria-${i + 1}`}
          style={{ display: 'flex', flexDirection: 'column', gap: 10 }}
        >
          {crias.length > 1 && <strong>{i + 1}ª cria</strong>}
          <Escolha
            titulo="Sexo"
            valor={c.sexo}
            opcoes={[
              ['Macho', 'Macho'],
              ['Fêmea', 'Fêmea'],
            ]}
            onChange={(v) => mudar(i, { sexo: v as CriaParto['sexo'] })}
          />
          <Escolha
            titulo="Nasceu"
            valor={c.vivo ? 'viva' : 'morta'}
            opcoes={[
              ['viva', 'Viva'],
              ['morta', 'Morta'],
            ]}
            onChange={(v) => mudar(i, { vivo: v === 'viva' })}
          />
          {c.vivo && (
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
              <label className="tauze-label" style={rotulo}>
                Peso em kg (se pesou)
                <input
                  className="tauze-input"
                  style={campo}
                  inputMode="decimal"
                  value={c.peso}
                  onChange={(e) => mudar(i, { peso: e.target.value })}
                />
              </label>
              <label className="tauze-label" style={rotulo}>
                Brinco (se já tem)
                <input
                  className="tauze-input"
                  style={campo}
                  value={c.brinco}
                  onChange={(e) => mudar(i, { brinco: e.target.value })}
                />
              </label>
            </div>
          )}
        </div>
      ))}
      <Escolha
        titulo="Precisou de ajuda para nascer?"
        valor={comAjuda ? 'sim' : 'nao'}
        opcoes={[
          ['nao', 'Não'],
          ['sim', 'Sim'],
        ]}
        onChange={(v) => setComAjuda(v === 'sim')}
      />
      <button
        type="button"
        onClick={() => setCrias((p) => (p.length > 1 ? p.slice(0, 1) : [...p, criaSemSexo()]))}
        style={{ ...campo, background: 'transparent', color: 'inherit', cursor: 'pointer' }}
        className="tauze-input"
      >
        {crias.length > 1 ? 'Foi uma cria só' : 'Nasceram gêmeos'}
      </button>
      <button
        type="button"
        className="primary-btn"
        style={{ minHeight: 56 }}
        disabled={salvando}
        onClick={() => void salvar()}
      >
        {salvando ? 'Salvando…' : 'Registrar nascimento'}
      </button>
      <p style={{ margin: 0, fontSize: 13, color: 'hsl(var(--text-muted))' }}>
        Sem brinco, a cria recebe um provisório com o número da mãe. Troque quando brincar.
      </p>
    </div>
  );
};
