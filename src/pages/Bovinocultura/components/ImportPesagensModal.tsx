import { quantia } from '../../../utils/format';
import { pesagemMinKg } from '../../../constants/especies';
import { concordar } from '../../../lib/concordar';
import React, { useRef, useState } from 'react';
import { Scale } from 'lucide-react';
import { useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import {
  IMPORT_MAX_FILE_BYTES,
  lerPlanilha,
  normalizarCabecalho,
  parseData,
  parseNumero,
} from '../../../utils/animalImport';
import { enviarEmBlocos } from '../../../utils/enviarEmBlocos';
import { foiTempoEsgotado, SERVIDOR_DEMOROU } from '../../../lib/tempoEsgotado';

/**
 * REB-37: importa pesagens históricas por brinco (ou chip). A planilha inteira é conferida antes: com uma linha
 * errada, nada entra. Depois grava em blocos, para caber no limite de tempo do servidor.
 */
const MAX_LINHAS = 1000;
const LINHAS_POR_BLOCO = 100;
const MENOR_BLOCO = 10;

interface ErroDeLinha {
  linha: number;
  brinco?: string;
  erro: string;
}

const textoDosErros = (erros: ErroDeLinha[]) =>
  erros.slice(0, 50).map((x) => `Linha ${x.linha} (${x.brinco ?? ''}): ${x.erro}`);

const errosDaMensagem = (mensagem: string | undefined): ErroDeLinha[] | null => {
  const m = /IMPORTACAO_PESAGENS:\s*(\[.*\])/s.exec(mensagem ?? '');
  try {
    return m ? JSON.parse(m[1]) : null;
  } catch {
    return null;
  }
};

interface Props {
  isOpen: boolean;
  onClose: () => void;
  activeTenantId: string;
  activeFarmId: string | null;
  especieId?: string | null;
}

interface LinhaPesagem {
  linha: number;
  brinco: string;
  rfid: string;
  data_pesagem: string | null;
  peso: number | null;
  jejum: string;
}

const ALIAS: Record<string, 'brinco' | 'rfid' | 'data' | 'peso' | 'jejum'> = {
  brinco: 'brinco',
  identificacao: 'brinco',
  rfid: 'rfid',
  chip: 'rfid',
  brinco_eletronico: 'rfid',
  data: 'data',
  data_pesagem: 'data',
  peso: 'peso',
  peso_kg: 'peso',
  jejum: 'jejum',
  em_jejum: 'jejum',
};

export const ImportPesagensModal: React.FC<Props> = ({
  isOpen,
  onClose,
  activeTenantId,
  activeFarmId,
  especieId,
}) => {
  const queryClient = useQueryClient();
  const inputRef = useRef<HTMLInputElement>(null);
  const [linhas, setLinhas] = useState<LinhaPesagem[]>([]);
  const [problemas, setProblemas] = useState<string[]>([]);
  const [enviando, setEnviando] = useState(false);
  const [gravadas, setGravadas] = useState(0);

  const fechar = () => {
    setLinhas([]);
    setProblemas([]);
    onClose();
  };

  const abrirArquivo = async (file: File | undefined | null) => {
    if (!file) {
      return;
    }
    if (file.size > IMPORT_MAX_FILE_BYTES) {
      toast.error('Arquivo grande demais (máximo 10 MB).');
      return;
    }
    try {
      const matriz = await lerPlanilha(file);
      const [cab = [], ...dados] = matriz;
      const idx: Partial<Record<'brinco' | 'rfid' | 'data' | 'peso' | 'jejum', number>> = {};
      cab.forEach((h, i) => {
        const k = ALIAS[normalizarCabecalho(h)];
        if (k && idx[k] === undefined) {
          idx[k] = i;
        }
      });
      const erros: string[] = [];
      if (idx.peso === undefined || idx.data === undefined) {
        erros.push('A planilha precisa das colunas data e peso, e de brinco (ou rfid).');
      }
      if (idx.brinco === undefined && idx.rfid === undefined) {
        erros.push('Falta a coluna brinco ou rfid.');
      }
      const minimo = pesagemMinKg(especieId);
      const lista: LinhaPesagem[] = [];
      dados.forEach((cels, i) => {
        if (!cels.some((c) => String(c ?? '').trim() !== '')) {
          return;
        }
        const linha = i + 2;
        const get = (k: keyof typeof idx) =>
          idx[k] === undefined ? '' : String(cels[idx[k] as number] ?? '').trim();
        const d = parseData(get('data'));
        const p = parseNumero(get('peso'));
        if (!d.ok || !d.value) {
          erros.push(`Linha ${linha}: data inválida.`);
        }
        if (!p.ok || p.value === null || p.value < minimo || p.value > 1500) {
          erros.push(`Linha ${linha}: peso inválido (${quantia(minimo)} a 1500 kg).`);
        }
        lista.push({
          linha,
          brinco: get('brinco'),
          rfid: get('rfid'),
          data_pesagem: d.ok ? d.value : null,
          peso: p.ok ? p.value : null,
          jejum: get('jejum'),
        });
      });
      if (lista.length > MAX_LINHAS) {
        erros.push(`Máximo de ${MAX_LINHAS} linhas por arquivo (tem ${lista.length}).`);
      }
      setLinhas(lista);
      setProblemas(erros.slice(0, 50));
    } catch (e: any) {
      toast.error(`Não consegui ler o arquivo: ${e?.message ?? e}`);
    }
  };

  const enviar = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!activeFarmId) {
      toast.error('Selecione uma fazenda antes de importar as pesagens.');
      return;
    }
    if (linhas.length === 0 || problemas.length > 0) {
      return;
    }
    setEnviando(true);
    setGravadas(0);
    try {
      const chamar = (p_linhas: LinhaPesagem[], p_so_validar: boolean) =>
        supabase.rpc('rpc_importar_pesagens', {
          p_tenant_id: activeTenantId,
          p_fazenda_id: activeFarmId,
          p_linhas: p_linhas as any,
          p_so_validar,
        } as any);

      const conferencia = await chamar(linhas, true);
      if (conferencia.error) {
        throw conferencia.error;
      }
      const errosDaPlanilha = ((conferencia.data as any)?.erros ?? []) as ErroDeLinha[];
      if (errosDaPlanilha.length > 0) {
        setProblemas(textoDosErros(errosDaPlanilha));
        toast.error('Nada foi importado: corrija as linhas indicadas e envie de novo.');
        return;
      }

      let importadas = 0;
      let jaExistiam = 0;
      const { restantes, erro } = await enviarEmBlocos(
        linhas,
        LINHAS_POR_BLOCO,
        MENOR_BLOCO,
        async (bloco) => {
          const { data, error } = await chamar(bloco, false);
          if (!error) {
            importadas += Number((data as any)?.importados ?? 0);
            jaExistiam += Number((data as any)?.ja_existiam ?? 0);
          }
          return { error };
        },
        setGravadas
      );
      if (importadas > 0) {
        queryClient.invalidateQueries({ queryKey: ['report'] });
      }
      if (erro) {
        // o que entrou fica; a lista passa a ter só o que falta, e o botão envia o resto
        setLinhas(restantes);
        const errosDoBloco = errosDaMensagem(erro.message);
        if (errosDoBloco) {
          setProblemas(textoDosErros(errosDoBloco));
        }
        const motivo = foiTempoEsgotado(erro)
          ? SERVIDOR_DEMOROU
          : errosDoBloco
            ? 'veja as linhas indicadas.'
            : erro.message;
        toast.error(
          concordar(
            `${importadas.toLocaleString('pt-BR')} pesagem(ns) gravada(s), ${restantes.length.toLocaleString('pt-BR')} por enviar: ${motivo}`
          ),
          { duration: 10_000 }
        );
        return;
      }
      toast.success(
        concordar(`${importadas.toLocaleString('pt-BR')} pesagem(ns) importada(s).`) +
          (jaExistiam > 0 ? ` ${jaExistiam.toLocaleString('pt-BR')} já estavam gravadas.` : '')
      );
      fechar();
    } catch (err: any) {
      toast.error(
        `Erro ao importar pesagens: ${foiTempoEsgotado(err) ? SERVIDOR_DEMOROU : (err?.message ?? err)}`
      );
    } finally {
      setEnviando(false);
    }
  };

  return (
    <SidePanel
      size="large"
      isOpen={isOpen}
      onClose={fechar}
      onSubmit={enviar}
      title="Importar pesagens"
      subtitle="Pesagens históricas por brinco ou chip. A planilha é conferida inteira antes de gravar."
      icon={Scale}
      submitLabel={concordar(`Importar ${linhas.length.toLocaleString('pt-BR')} pesagem(ns)`)}
      submitDisabled={linhas.length === 0 || problemas.length > 0}
      loading={enviando}
    >
      <p style={{ fontSize: 13 }}>
        Colunas: <strong>brinco</strong> (ou <strong>rfid</strong>), <strong>data</strong>,{' '}
        <strong>peso</strong> e, se quiser, <strong>jejum</strong> (S/N). Máximo de {MAX_LINHAS}{' '}
        linhas.
      </p>
      <input
        ref={inputRef}
        type="file"
        accept=".csv,.xlsx,.xls"
        onChange={(e) => abrirArquivo(e.target.files?.[0])}
      />
      {linhas.length > 0 && (
        <p style={{ fontSize: 13 }}>
          {concordar(`${linhas.length.toLocaleString('pt-BR')} linha(s) lida(s).`)}
        </p>
      )}
      {enviando && gravadas > 0 && (
        <p role="status" style={{ fontSize: 13 }}>
          {gravadas.toLocaleString('pt-BR')} de {linhas.length.toLocaleString('pt-BR')} gravadas...
        </p>
      )}
      {problemas.length > 0 && (
        <ul style={{ color: 'hsl(var(--danger))', fontSize: 12, paddingLeft: 18 }}>
          {problemas.map((p, i) => (
            <li key={i}>{p}</li>
          ))}
        </ul>
      )}
    </SidePanel>
  );
};
