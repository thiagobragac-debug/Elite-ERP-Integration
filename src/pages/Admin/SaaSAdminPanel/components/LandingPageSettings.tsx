import React, { useState } from 'react';
import { ChevronDown, ChevronUp, Plus, Trash2 } from 'lucide-react';
import { ToggleSwitch } from '../../../../components/UI/ToggleSwitch';
import { useSystemSettings, type SystemSettings } from '../../../../contexts/SystemSettingsContext';
import { SUBTITULO, TITULO } from '../../../Inicio/conteudo';
import { BarraSalvar, Bloco, CampoSite, gravarConfiguracao } from './SiteForm';

const TEXTOS = [
  'landing_hero_title',
  'landing_hero_subtitle',
  'landing_seo_description',
  'landing_whatsapp',
  'landing_contact_email',
  'landing_analytics_id',
  'landing_pixel_id',
  'landing_social_instagram',
  'landing_social_linkedin',
  'landing_social_youtube',
] as const;
type Texto = (typeof TEXTOS)[number];

/** Só as opções que a página inicial usa. */
const lerFormulario = (s: SystemSettings) => ({
  ...(Object.fromEntries(TEXTOS.map((k) => [k, s[k] ?? ''])) as Record<Texto, string>),
  landing_show_faq: s.landing_show_faq,
  landing_faq_items: s.landing_faq_items,
  landing_testimonials: s.landing_testimonials,
});

const endereco = (v: string) => {
  const t = v.trim().replace(/^@/, '');
  return !t || /^https?:\/\//i.test(t) ? t : `https://${t}`;
};

const icone = { background: 'none', border: 'none', cursor: 'pointer', padding: 6 } as const;

/** Lista de textos com ordem: perguntas ou depoimentos. */
function Lista<T extends object>({
  itens,
  mudar,
  nome,
  children,
}: {
  itens: T[];
  mudar: (novos: T[]) => void;
  nome: string;
  children: (item: T, alterar: (parte: Partial<T>) => void, i: number) => React.ReactNode;
}) {
  const trocar = (a: number, b: number) => {
    const novos = [...itens];
    [novos[a], novos[b]] = [novos[b], novos[a]];
    mudar(novos);
  };
  return (
    <>
      {itens.map((item, i) => (
        <div
          key={i}
          style={{
            padding: 18,
            background: 'hsl(var(--bg-main))',
            border: '1px solid hsl(var(--border))',
            borderRadius: 12,
            display: 'flex',
            flexDirection: 'column',
            gap: 12,
          }}
        >
          <div style={{ display: 'flex', alignItems: 'center', color: 'hsl(var(--text-muted))' }}>
            <strong style={{ flex: 1, fontSize: 13 }}>
              {nome} {i + 1}
            </strong>
            <button
              type="button"
              style={icone}
              aria-label={`Subir ${nome} ${i + 1}`}
              disabled={i === 0}
              onClick={() => trocar(i, i - 1)}
            >
              <ChevronUp size={16} />
            </button>
            <button
              type="button"
              style={icone}
              aria-label={`Descer ${nome} ${i + 1}`}
              disabled={i === itens.length - 1}
              onClick={() => trocar(i, i + 1)}
            >
              <ChevronDown size={16} />
            </button>
            <button
              type="button"
              style={icone}
              aria-label={`Excluir ${nome} ${i + 1}`}
              onClick={() => mudar(itens.filter((_, j) => j !== i))}
            >
              <Trash2 size={16} />
            </button>
          </div>
          {children(
            item,
            (parte) => mudar(itens.map((x, j) => (j === i ? { ...x, ...parte } : x))),
            i
          )}
        </div>
      ))}
    </>
  );
}

const Adicionar: React.FC<{ aoClicar: () => void }> = ({ aoClicar }) => (
  <button
    type="button"
    onClick={aoClicar}
    style={{
      display: 'inline-flex',
      alignItems: 'center',
      gap: 6,
      padding: '8px 14px',
      background: 'hsl(var(--bg-main))',
      color: 'hsl(var(--text-primary))',
      border: '1px solid hsl(var(--border))',
      borderRadius: 8,
      cursor: 'pointer',
      fontSize: 13,
      fontWeight: 600,
    }}
  >
    <Plus size={14} /> Adicionar
  </button>
);

export const LandingPageSettings: React.FC = () => {
  const { settings, refreshSettings } = useSystemSettings();
  const [form, setForm] = useState(() => lerFormulario(settings));
  const [salvando, setSalvando] = useState(false);

  const [anterior, setAnterior] = useState(settings);
  if (anterior !== settings) {
    setAnterior(settings);
    setForm(lerFormulario(settings));
  }

  const mudar = (parte: Partial<typeof form>) => setForm((f) => ({ ...f, ...parte }));
  const campo = (k: Texto) => ({
    id: k,
    valor: form[k],
    mudar: (v: string) => mudar({ [k]: v }),
  });

  const salvar = async () => {
    setSalvando(true);
    // pergunta ou depoimento em branco não vai para a página
    const pronto = {
      ...form,
      landing_faq_items: form.landing_faq_items.filter((p) => p.q.trim() && p.a.trim()),
      landing_testimonials: form.landing_testimonials.filter((d) => d.name.trim() && d.text.trim()),
    };
    if (await gravarConfiguracao(pronto)) {
      await refreshSettings();
    }
    setSalvando(false);
  };

  return (
    <div className="saas-view-wrapper management-content" style={{ width: '100%', maxWidth: 820 }}>
      <div style={{ display: 'flex', flexDirection: 'column', gap: 24 }}>
        <Bloco titulo="Abertura da página">
          <CampoSite
            {...campo('landing_hero_title')}
            rotulo="Título"
            exemplo={TITULO}
            ajuda="Em branco, vale o texto de exemplo."
          />
          <CampoSite
            {...campo('landing_hero_subtitle')}
            rotulo="Texto de apoio"
            exemplo={SUBTITULO}
            linhas={3}
          />
        </Bloco>

        <Bloco titulo="Contato e redes">
          <CampoSite
            {...campo('landing_whatsapp')}
            rotulo="WhatsApp de vendas"
            exemplo="5562912345678"
            ajuda="Com 55 e DDD, só números. Em branco, os botões de WhatsApp não aparecem."
            aoSair={() => mudar({ landing_whatsapp: form.landing_whatsapp.replace(/\D/g, '') })}
          />
          <CampoSite
            {...campo('landing_contact_email')}
            rotulo="E-mail de contato"
            exemplo="contato@tauze.com.br"
            ajuda="Também recebe o aviso de cada contato feito pelo site."
          />
          {(
            [
              ['landing_social_instagram', 'Instagram', 'https://instagram.com/suaempresa'],
              ['landing_social_linkedin', 'LinkedIn', 'https://linkedin.com/company/suaempresa'],
              ['landing_social_youtube', 'YouTube', 'https://youtube.com/@suaempresa'],
            ] as const
          ).map(([k, rotulo, exemplo]) => (
            <CampoSite
              key={k}
              {...campo(k)}
              rotulo={rotulo}
              exemplo={exemplo}
              aoSair={() => mudar({ [k]: endereco(form[k]) })}
            />
          ))}
        </Bloco>

        <Bloco
          titulo="Perguntas frequentes"
          acao={
            <Adicionar
              aoClicar={() =>
                mudar({ landing_faq_items: [...form.landing_faq_items, { q: '', a: '' }] })
              }
            />
          }
        >
          <ToggleSwitch
            label="Mostrar esta parte na página"
            checked={form.landing_show_faq}
            onChange={(v) => mudar({ landing_show_faq: v })}
            size="sm"
          />
          {form.landing_faq_items.length === 0 && (
            <p style={{ fontSize: 13, color: 'hsl(var(--text-muted))', margin: 0 }}>
              A página mostra as perguntas de fábrica. Ao adicionar a primeira, só as suas aparecem.
            </p>
          )}
          <Lista
            nome="Pergunta"
            itens={form.landing_faq_items}
            mudar={(landing_faq_items) => mudar({ landing_faq_items })}
          >
            {(p, alterar, i) => (
              <>
                <CampoSite
                  id={`pergunta-${i}`}
                  rotulo="Pergunta"
                  valor={p.q}
                  mudar={(q) => alterar({ q })}
                />
                <CampoSite
                  id={`resposta-${i}`}
                  rotulo="Resposta"
                  valor={p.a}
                  mudar={(a) => alterar({ a })}
                  linhas={3}
                />
              </>
            )}
          </Lista>
        </Bloco>

        <Bloco
          titulo="Depoimentos"
          acao={
            <Adicionar
              aoClicar={() =>
                mudar({
                  landing_testimonials: [
                    ...form.landing_testimonials,
                    { name: '', role: '', text: '' },
                  ],
                })
              }
            />
          }
        >
          {form.landing_testimonials.length === 0 && (
            <p style={{ fontSize: 13, color: 'hsl(var(--text-muted))', margin: 0 }}>
              Sem depoimentos, esta parte não aparece. Publique só o que o cliente disse e
              autorizou.
            </p>
          )}
          <Lista
            nome="Depoimento"
            itens={form.landing_testimonials}
            mudar={(landing_testimonials) => mudar({ landing_testimonials })}
          >
            {(d, alterar, i) => (
              <>
                <CampoSite
                  id={`depoimento-nome-${i}`}
                  rotulo="Nome"
                  valor={d.name}
                  mudar={(name) => alterar({ name })}
                />
                <CampoSite
                  id={`depoimento-cargo-${i}`}
                  rotulo="Quem é"
                  valor={d.role}
                  mudar={(role) => alterar({ role })}
                  exemplo="Pecuarista em Goiás, 800 cabeças"
                />
                <CampoSite
                  id={`depoimento-texto-${i}`}
                  rotulo="Depoimento"
                  valor={d.text}
                  mudar={(text) => alterar({ text })}
                  linhas={3}
                />
              </>
            )}
          </Lista>
        </Bloco>

        <Bloco titulo="Busca e medição">
          <CampoSite
            {...campo('landing_seo_description')}
            rotulo="Descrição para o Google"
            linhas={2}
            ajuda="O texto que aparece embaixo do título no resultado da busca. Até 160 letras."
          />
          <CampoSite
            {...campo('landing_analytics_id')}
            rotulo="Google Analytics"
            exemplo="G-XXXXXXXXXX"
            ajuda="Só mede quem aceitar os cookies no aviso da página."
          />
          <CampoSite
            {...campo('landing_pixel_id')}
            rotulo="Pixel do Facebook"
            exemplo="000000000000000"
          />
        </Bloco>
      </div>
      <BarraSalvar
        mudou={JSON.stringify(form) !== JSON.stringify(lerFormulario(settings))}
        salvando={salvando}
        salvar={() => void salvar()}
      />
    </div>
  );
};
