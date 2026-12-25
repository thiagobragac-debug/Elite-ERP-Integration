import { quantia } from '../../../utils/format';
import { TIPOS_MANEJO_FORM } from '../../../constants/sanidade';
import { concordar, quantos } from '../../../lib/concordar';
import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Plus, ScanLine, Trash2, Undo2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { daMesmaEspecie } from '../../../constants/especies';
import { useCriacao } from '../../../hooks/useCriacao';
import { supabase } from '../../../lib/supabase';
import { buscarProdutosDoCarrinho } from '../../../lib/carrinhoCampo';
import {
  salvarManejoSanitario,
  salvarPesagens,
  type HealthItem,
} from '../../../lib/offlineJobHandlers';
import { STATUS_SEM_PESAGEM } from '../../../utils/zootecnia';
import {
  desfazLeitura,
  montaItensDaSessao,
  montaPesagensDaSessao,
  normalizaLeitura,
  registraLeitura,
  type AnimalLido,
  type ManejoDaSessao,
} from './curralSessao';
import { hojeBrasilia } from '../../../utils/date';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { escolherPorBrinco, filtroDoBrinco } from '../../../lib/animalPorBrinco';

type AchadoNoCurral = AnimalLido & {
  status?: string | null;
  sexo?: string | null;
  lotes?: { nome?: string } | null;
};

interface Props {
  isOpen: boolean;
  onClose: () => void;
  activeTenantId: string;
  activeFarmId: string | null;
  onSuccess: () => void;
}

const hojeLocal = () => hojeBrasilia();

const novoManejo = (): ManejoDaSessao => ({
  chave: Math.random().toString(36).slice(2),
  tipo: 'vacina',
  titulo: '',
  produto: '',
  produto_id: null,
  dose: '',
  via_aplicacao: 'SC',
});

const botao: React.CSSProperties = {
  minHeight: 48,
  fontSize: 15,
  fontWeight: 700,
  cursor: 'pointer',
};

/**
 * SAN-21: sessão de curral. Campo único com foco permanente que aceita brinco visual ou eletrônico;
 * Enter confirma. Ao encerrar envia UM manejo por produto com `animal_ids` (SAN-13) e as pesagens
 * digitadas, pela fila offline.
 */
export const CurralSessaoModal: React.FC<Props> = ({
  isOpen,
  onClose,
  activeTenantId,
  activeFarmId,
  onSuccess,
}) => {
  const [data, setData] = useState(hojeLocal());
  const [responsavel, setResponsavel] = useState('');
  const [manejos, setManejos] = useState<ManejoDaSessao[]>([novoManejo()]);
  const [produtos, setProdutos] = useState<Array<{ id: string; nome: string }>>([]);
  const [lidos, setLidos] = useState<AnimalLido[]>([]);
  const [leitura, setLeitura] = useState('');
  const [aviso, setAviso] = useState<{ texto: string; erro: boolean } | null>(null);
  const [enviando, setEnviando] = useState(false);
  const [opcoes, setOpcoes] = useState<AchadoNoCurral[]>([]);
  const campo = useRef<HTMLInputElement>(null);

  useEffect(() => {
    if (!isOpen) {
      return;
    }
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setLidos([]);
    setManejos([novoManejo()]);
    setAviso(null);
    setOpcoes([]);
    // LIVE-43: só produtos de categorias da Sanidade (ração e milho não são produto sanitário).
    buscarProdutosDoCarrinho(activeTenantId, 'bovinocultura_sanidade', 'movement').then(
      ({ data: rows }) =>
        setProdutos(
          ([...(rows ?? [])] as Array<{ id: string; nome: string; is_storable?: boolean }>)
            .filter((p) => p.is_storable !== false)
            .map((p) => ({ id: p.id, nome: p.nome }))
            .sort((a, b) => a.nome.localeCompare(b.nome))
        )
    );
  }, [isOpen, activeTenantId]);

  const ultimo = lidos[lidos.length - 1];
  const manejosValidos = useMemo(() => manejos.filter((m) => m.titulo.trim() !== ''), [manejos]);

  const { especieId } = useCriacao();
  const volta = () => setTimeout(() => campo.current?.focus(), 0);

  const ler = async () => {
    const codigo = normalizaLeitura(leitura);
    setLeitura('');
    setOpcoes([]);
    if (!codigo) {
      return;
    }
    let q = supabase
      .from('animais')
      .select(
        'id, brinco, sexo, categoria, peso_atual, fazenda_id, status, especie_id, lotes(nome)'
      )
      .eq('tenant_id', activeTenantId)
      .is('deleted_at', null)
      .or(filtroDoBrinco(codigo));
    if (activeFarmId) {
      q = q.eq('fazenda_id', activeFarmId);
    }
    const { data: lidosDoBanco, error } = await q.limit(20);
    if (error) {
      setAviso({ texto: `Erro ao buscar o brinco ${codigo}: ${error.message}`, erro: true });
      volta();
      return;
    }
    const achados = (lidosDoBanco ?? []).filter(daMesmaEspecie(especieId));
    if (achados.length === 0 && lidosDoBanco?.length) {
      setAviso({
        texto: `Brinco ${codigo} é de outra criação. Troque a criação na tela de Sanidade.`,
        erro: true,
      });
      volta();
      return;
    }
    const achado = escolherPorBrinco(achados as unknown as AchadoNoCurral[], {
      fazendaId: activeFarmId,
    });
    if (achado.tipo === 'nenhum') {
      setAviso({ texto: `Brinco ${codigo} não encontrado.`, erro: true });
      volta();
      return;
    }
    if (achado.tipo === 'ambiguo') {
      const vivos = (achados as unknown as AchadoNoCurral[]).filter(
        (x) => !STATUS_SEM_PESAGEM.includes(String(x.status ?? ''))
      );
      setOpcoes(vivos);
      setAviso({
        texto: vivos.length
          ? `Há ${vivos.length} animais com o brinco ${codigo}. Toque no que está no tronco.`
          : `Brinco ${codigo}: só há animais que já saíram do rebanho.`,
        erro: true,
      });
      volta();
      return;
    }
    incluir(achado.animal);
  };

  const incluir = (a: AchadoNoCurral) => {
    setOpcoes([]);
    if (STATUS_SEM_PESAGEM.includes(String(a.status ?? ''))) {
      setAviso({
        texto:
          a.status === 'A_CHEGAR'
            ? `Brinco ${a.brinco}: comprado, mas ainda não chegou. Registre a chegada em Compras de animais.`
            : `Brinco ${a.brinco}: animal baixado (${a.status}).`,
        erro: true,
      });
      volta();
      return;
    }
    const r = registraLeitura(lidos, {
      id: a.id,
      brinco: a.brinco,
      categoria: a.categoria,
      peso_atual: a.peso_atual,
      fazenda_id: a.fazenda_id,
      lote: a.lotes?.nome ?? null,
    });
    if (r.tipo === 'repetido') {
      setAviso({ texto: `Brinco ${r.brinco} já foi lido nesta sessão.`, erro: true });
    } else if (r.tipo === 'ok') {
      setLidos(r.lidos);
      setAviso({ texto: `Lido: ${a.brinco}`, erro: false });
    }
    volta();
  };

  const encerrar = async () => {
    if (lidos.length === 0) {
      setAviso({ texto: 'Leia ao menos um brinco antes de encerrar.', erro: true });
      return;
    }
    if (manejosValidos.length === 0 && !lidos.some((a) => a.peso)) {
      setAviso({ texto: 'Informe o manejo (título) ou um peso.', erro: true });
      return;
    }
    setEnviando(true);
    let manejoGravado = false;
    try {
      const fazendaId = (activeFarmId || lidos[0].fazenda_id) as string;
      const itens = montaItensDaSessao(manejos, lidos, data, responsavel, () =>
        crypto.randomUUID()
      );
      let fila = 0;
      if (itens.length > 0) {
        const r = await salvarManejoSanitario(itens as unknown as HealthItem[], {
          tenantId: activeTenantId,
          fazendaId,
          label: concordar(`Sessão de curral · ${lidos.length} animal(is)`),
        });
        fila += r === 'queued' ? 1 : 0;
        manejoGravado = true;
      }
      const pesagens = montaPesagensDaSessao(lidos, activeTenantId, fazendaId, data);
      if (pesagens.length > 0) {
        const r = await salvarPesagens(pesagens, {
          brincos: Object.fromEntries(lidos.map((a) => [a.id, a.brinco])),
        });
        fila += r === 'queued' ? 1 : 0;
      }
      toast.success(
        fila > 0
          ? `📵 Sessão guardada neste aparelho (${quantos(lidos.length, 'animal', 'animais')}); sobe ao voltar o sinal.`
          : concordar(`Sessão encerrada: ${lidos.length} animal(is).`)
      );
      onSuccess();
      onClose();
    } catch (e) {
      const motivo = (e as Error).message || 'Erro ao encerrar a sessão.';
      if (manejoGravado) {
        // Encerrar de novo não pode aplicar o produto outra vez: só as pesagens voltam a ser enviadas.
        setManejos([novoManejo()]);
      }
      setAviso({
        texto: manejoGravado
          ? `O manejo já foi gravado. Faltam só as pesagens: ${motivo} Corrija e encerre de novo.`
          : motivo,
        erro: true,
      });
    } finally {
      setEnviando(false);
    }
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={(e) => {
        e.preventDefault();
        void encerrar();
      }}
      title="Sessão de curral"
      subtitle="Leia o brinco (visual ou eletrônico) e aperte Enter; encerre para gravar tudo de uma vez."
      icon={ScanLine}
      submitLabel={`Encerrar sessão (${lidos.length})`}
      loading={enviando}
      size="medium"
    >
      <div
        style={{ display: 'flex', flexDirection: 'column', gap: 12 }}
        data-testid="curral-sessao"
      >
        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
          <input
            className="tauze-input"
            type="date"
            value={data}
            max={hojeLocal()}
            onChange={(e) => setData(e.target.value)}
            aria-label="Data da sessão"
            style={{ minHeight: 48, flex: 1 }}
          />
          <input
            className="tauze-input"
            placeholder="Responsável"
            value={responsavel}
            onChange={(e) => setResponsavel(e.target.value)}
            style={{ minHeight: 48, flex: 2 }}
          />
        </div>

        {manejos.map((m, i) => (
          <div
            key={m.chave}
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: 6,
              border: '1px solid hsl(var(--border))',
              borderRadius: 10,
              padding: 8,
            }}
          >
            <select
              className="tauze-input"
              value={m.tipo}
              onChange={(e) =>
                setManejos(
                  manejos.map((x) => (x.chave === m.chave ? { ...x, tipo: e.target.value } : x))
                )
              }
              style={{ minHeight: 48 }}
              aria-label="Tipo de manejo"
            >
              {TIPOS_MANEJO_FORM.filter((t) => t.value !== 'cirurgia').map((t) => (
                <option key={t.value} value={t.value}>
                  {t.label}
                </option>
              ))}
            </select>
            <input
              className="tauze-input"
              placeholder="Manejo (ex.: Vacina aftosa)"
              value={m.titulo}
              onChange={(e) =>
                setManejos(
                  manejos.map((x) => (x.chave === m.chave ? { ...x, titulo: e.target.value } : x))
                )
              }
              style={{ minHeight: 48 }}
            />
            <select
              className="tauze-input"
              value={m.produto_id ?? ''}
              onChange={(e) => {
                const p = produtos.find((x) => x.id === e.target.value);
                setManejos(
                  manejos.map((x) =>
                    x.chave === m.chave
                      ? { ...x, produto_id: p?.id ?? null, produto: p?.nome ?? '' }
                      : x
                  )
                );
              }}
              style={{ minHeight: 48 }}
              aria-label="Produto do estoque"
            >
              <option value="">Produto do estoque (opcional)</option>
              {produtos.map((p) => (
                <option key={p.id} value={p.id}>
                  {p.nome}
                </option>
              ))}
            </select>
            <div style={{ display: 'flex', gap: 6 }}>
              <input
                className="tauze-input"
                placeholder="Dose por animal (ex.: 2 ml)"
                value={m.dose}
                onChange={(e) =>
                  setManejos(
                    manejos.map((x) => (x.chave === m.chave ? { ...x, dose: e.target.value } : x))
                  )
                }
                style={{ minHeight: 48, flex: 1 }}
              />
              {manejos.length > 1 && (
                <button
                  type="button"
                  aria-label={`Remover manejo ${i + 1}`}
                  onClick={() => setManejos(manejos.filter((x) => x.chave !== m.chave))}
                  style={{ ...botao, minWidth: 48 }}
                >
                  <Trash2 size={16} />
                </button>
              )}
            </div>
          </div>
        ))}
        <button type="button" onClick={() => setManejos([...manejos, novoManejo()])} style={botao}>
          <Plus size={14} /> Outro manejo na sessão
        </button>

        <input
          ref={campo}
          className="tauze-input"
          autoFocus
          inputMode="text"
          placeholder="Brinco (visual ou eletrônico) + Enter"
          value={leitura}
          onChange={(e) => setLeitura(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === 'Enter') {
              e.preventDefault();
              void ler();
            }
          }}
          // volta sozinho para a próxima leitura, menos quando a pessoa foi para outro campo
          onBlur={(e) => {
            if (!e.relatedTarget) {
              volta();
            }
          }}
          aria-label="Leitura do brinco"
          style={{ minHeight: 56, fontSize: 18, fontWeight: 800 }}
        />

        {aviso && (
          <div
            role={aviso.erro ? 'alert' : 'status'}
            style={{ fontWeight: 700, color: aviso.erro ? 'hsl(0 84% 45%)' : 'hsl(142 71% 30%)' }}
          >
            {aviso.texto}
          </div>
        )}

        {opcoes.map((o) => (
          <button key={o.id} type="button" onClick={() => incluir(o)} style={botao}>
            #{o.brinco} · {o.categoria || (o.sexo === 'F' ? 'Fêmea' : 'Macho')} · lote{' '}
            {o.lotes?.nome || '—'} · {o.peso_atual == null ? '—' : quantia(o.peso_atual)} kg
          </button>
        ))}

        {ultimo && (
          <div style={{ border: '1px solid hsl(var(--border))', borderRadius: 10, padding: 10 }}>
            <div style={{ fontWeight: 800, fontSize: 16 }}>#{ultimo.brinco}</div>
            <div style={{ fontSize: 12 }}>
              {ultimo.categoria || '—'} · lote {ultimo.lote || '—'} · último peso{' '}
              {ultimo.peso_atual == null ? '—' : quantia(ultimo.peso_atual)} kg
            </div>
            <CampoNumero
              className="tauze-input"
              placeholder="Peso agora (kg), opcional"
              aria-label="Peso agora"
              onKeyDown={(e) => {
                // Enter volta para a leitura; sem isto encerrava a sessão no meio
                if (e.key === 'Enter') {
                  e.preventDefault();
                  volta();
                }
              }}
              value={ultimo.peso ?? ''}
              onChange={(e) =>
                setLidos(
                  lidos.map((a) => (a.id === ultimo.id ? { ...a, peso: e.target.value } : a))
                )
              }
              style={{ minHeight: 48, marginTop: 6 }}
            />
          </div>
        )}

        <div style={{ fontWeight: 800 }}>Lidos nesta sessão: {lidos.length}</div>
        <ul
          style={{
            listStyle: 'none',
            padding: 0,
            margin: 0,
            display: 'flex',
            flexDirection: 'column',
            gap: 4,
          }}
        >
          {[...lidos].reverse().map((a) => (
            <li
              key={a.id}
              style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}
            >
              <span>
                #{a.brinco}
                {a.peso ? ` · ${quantia(a.peso)} kg` : ''}
              </span>
              <button
                type="button"
                aria-label={`Desfazer ${a.brinco}`}
                onClick={() => setLidos(desfazLeitura(lidos, a.id))}
                style={{ ...botao, minWidth: 48 }}
              >
                <Undo2 size={16} />
              </button>
            </li>
          ))}
        </ul>
      </div>
    </SidePanel>
  );
};
