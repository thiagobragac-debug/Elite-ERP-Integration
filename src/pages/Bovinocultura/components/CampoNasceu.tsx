import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { registrarPartoCampo } from '../../../lib/partoCampo';
import { hojeBrasilia } from '../../../utils/date';
import { MaisDados } from '../../../components/Campo/MaisDados';
import { nomeDoDia } from '../../../lib/campoMemoria';
import { DiaDoServico } from '../../Fleet/components/DiaDoServico';
import { PeDoCampo } from '../../../components/Campo/MolduraDoCampo';
import { DadosDaFicha } from '../../../components/Campo/DadosDaFicha';
import { quantia } from '../../../utils/format';
import { regrasDoAnimal } from '../../../constants/especies';
import { erroDasCrias, maximoDeCrias, novaCria, type CriaParto } from './CriasDoParto';

interface Props {
  tenantId: string;
  fazendaPadrao: string | null;
  mae: {
    id: string;
    brinco?: string;
    nome?: string | null;
    fazenda_id?: string | null;
    especie_id?: string | null;
    categoria?: string | null;
    peso_atual?: number | null;
  };
  /** Lote da matriz, para conferir quem é. */
  loteDaMae?: string;
  /** Brinco de animal vivo da mesma fazenda: sem sinal, o servidor só recusaria depois. */
  brincoEmUso: (brinco: string) => boolean;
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

const NOME_DO_PARTO: Record<number, string> = { 1: 'uma cria', 2: 'gêmeos', 3: 'trigêmeos' };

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
  loteDaMae,
  brincoEmUso,
  onTrocarMae,
  onFeito,
}) => {
  const [data, setData] = useState(hojeBrasilia());
  const [comAjuda, setComAjuda] = useState(false);
  const [crias, setCrias] = useState<CriaParto[]>([criaSemSexo()]);
  const [salvando, setSalvando] = useState(false);
  const [chave] = useState(() => `repro:campo:${crypto.randomUUID()}`);

  const peloNome = !!regrasDoAnimal(mae.especie_id)?.identificaPeloNome;

  const mudar = (i: number, patch: Partial<CriaParto>) =>
    setCrias((p) => p.map((c, k) => (k === i ? { ...c, ...patch } : c)));

  const salvar = async () => {
    if (!data || data > hojeBrasilia()) {
      toast.error('Confira o dia: a data não pode ficar vazia nem ser futura.');
      return;
    }
    if (crias.some((c) => c.vivo && !c.sexo)) {
      toast.error('Toque em Macho, Fêmea ou Morta.');
      return;
    }
    const usado = crias.find((c) => c.vivo && c.brinco.trim() && brincoEmUso(c.brinco));
    const erro =
      erroDasCrias(crias, mae.especie_id) ??
      (usado
        ? peloNome
          ? `Já existe um animal com o nome ${usado.brinco.trim()}. Use outro.`
          : `O brinco ${usado.brinco.trim()} já é de outro animal. Confira o número.`
        : null);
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
    <div className="campo-form campo-painel">
      <div className="campo-ficha">
        <div className="campo-animal">
          <div>
            {peloNome
              ? mae.nome?.trim() || mae.brinco || 'Mãe sem nome'
              : `Matriz ${mae.brinco ?? '—'}`}
          </div>
          <button type="button" className="campo-link" onClick={onTrocarMae}>
            Trocar
          </button>
        </div>
        <DadosDaFicha
          dados={[
            !!mae.categoria && { nome: 'Categoria', valor: mae.categoria },
            !!loteDaMae && { nome: 'Lote', valor: loteDaMae },
            !!mae.peso_atual && { nome: 'Último peso', valor: `${quantia(mae.peso_atual)} kg` },
          ]}
        />
      </div>
      <div className="campo-acao">
        {crias.map((c, i) => (
          <div
            // a cria não tem id antes de gravar; a lista só cresce ou perde a última
            key={`cria-${i + 1}`}
            style={{ display: 'flex', flexDirection: 'column', gap: 10 }}
          >
            {crias.length > 1 && <strong>{i + 1}ª cria</strong>}
            <Escolha
              titulo="O que nasceu?"
              valor={c.vivo ? c.sexo : 'morta'}
              opcoes={[
                ['Macho', 'Macho'],
                ['Fêmea', 'Fêmea'],
                ['morta', 'Morta'],
              ]}
              onChange={(v) =>
                mudar(
                  i,
                  v === 'morta'
                    ? { vivo: false, sexo: '' as CriaParto['sexo'] }
                    : { vivo: true, sexo: v as CriaParto['sexo'] }
                )
              }
            />
            {!c.vivo && (
              <Escolha
                titulo="Sexo (se deu para ver)"
                valor={c.sexo}
                opcoes={[
                  ['Macho', 'Era macho'],
                  ['Fêmea', 'Era fêmea'],
                ]}
                onChange={(v) => mudar(i, { sexo: v as CriaParto['sexo'] })}
              />
            )}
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
                  {peloNome ? 'Nome (se já tem)' : 'Brinco (se já tem)'}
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
        <MaisDados
          resumo={[
            nomeDoDia(data),
            comAjuda ? 'com ajuda no parto' : 'sem ajuda no parto',
            NOME_DO_PARTO[crias.length] ?? `${crias.length} crias`,
          ].join(', ')}
        >
          <DiaDoServico valor={data} onChange={setData} />
          <Escolha
            titulo="Precisou de ajuda para nascer?"
            valor={comAjuda ? 'sim' : 'nao'}
            opcoes={[
              ['nao', 'Não'],
              ['sim', 'Sim'],
            ]}
            onChange={(v) => setComAjuda(v === 'sim')}
          />
          <Escolha
            titulo="Quantas crias?"
            valor={String(crias.length)}
            opcoes={
              maximoDeCrias(mae.especie_id) > 3
                ? [
                    ['1', '1'],
                    ['2', '2'],
                    ['3', '3'],
                    ['4', '4'],
                  ]
                : [
                    ['1', 'Uma'],
                    ['2', 'Gêmeos'],
                  ]
            }
            onChange={(v) =>
              setCrias((p) => Array.from({ length: Number(v) }, (_, i) => p[i] ?? criaSemSexo()))
            }
          />
        </MaisDados>
        {crias.some((c) => c.vivo && !c.brinco.trim()) && (
          <p className="campo-aviso">
            {peloNome
              ? 'Sem nome, a cria aparece com o nome da mãe e o ano. Dê o nome depois, no cadastro.'
              : 'Sem brinco, a cria recebe um provisório com o número da mãe. Troque quando brincar.'}
          </p>
        )}
      </div>
      <PeDoCampo>
        <button
          type="button"
          className="primary-btn"
          disabled={salvando}
          onClick={() => void salvar()}
        >
          {salvando ? 'Salvando…' : 'Registrar nascimento'}
        </button>
      </PeDoCampo>
    </div>
  );
};
