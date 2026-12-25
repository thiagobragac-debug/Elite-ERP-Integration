import { readFileSync } from 'node:fs';
import { createRoutesFromElements, matchRoutes } from 'react-router-dom';
import { describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';
import { adminRoutes, aprovacoesRoute, perfilRoute } from '../../routes/AdminRoutes';
import { bovinoculturaRoutes } from '../../routes/BovinoculturaRoutes';
import { comprasRoutes } from '../../routes/ComprasRoutes';
import { estoqueRoutes } from '../../routes/EstoqueRoutes';
import { financeiroRoutes } from '../../routes/FinanceiroRoutes';
import { frotaRoutes } from '../../routes/FrotaRoutes';
import { harasRoutes } from '../../routes/HarasRoutes';
import { mercadoRoutes } from '../../routes/MercadoRoutes';
import { vendasRoutes } from '../../routes/VendasRoutes';

// As rotas soltas ficam no App.tsx, que não exporta a lista: vêm do texto dele.
const soltas = [...readFileSync('src/App.tsx', 'utf8').matchAll(/path="([^"]+)"/g)]
  .map((m) => m[1])
  .filter((p) => p !== '*')
  .map((p) => ({ path: p.startsWith('/') ? p : `/${p}` }));
const rotas = [
  ...soltas,
  ...[
    aprovacoesRoute,
    perfilRoute,
    adminRoutes,
    bovinoculturaRoutes,
    comprasRoutes,
    estoqueRoutes,
    financeiroRoutes,
    frotaRoutes,
    harasRoutes,
    mercadoRoutes,
    vendasRoutes,
  ].flatMap((r) => createRoutesFromElements(r)),
];

const existe = (link: string) => {
  const caminho = link.replace(/\$\{[^}]*\}?/g, 'x').split(/[?#]/)[0];
  const achou = matchRoutes(rotas, caminho);
  // parar só no módulo ("/estoque") abre uma tela vazia
  const fim = achou?.at(-1)?.route;
  return !!fim && (!fim.children || fim.children.some((f) => f.index));
};

describe('links internos', () => {
  it('todo link do sistema leva a uma tela que existe', { timeout: 30_000 }, () => {
    expect(existe('/admin/assinatura')).toBe(true);
    expect(existe('/assinatura')).toBe(false);
    const link =
      /(?:navigate\(|\b(?:to|href|url|link|rota|destino|path|action_url|voltar)\s*[=:]\s*\{?|\?\s*|:\s*|return\s+)(['"`])(\/[a-z][\w\-/]*(?:\/\$\{[^}]+\})?[^'"`\s]*)\1/g;
    const quebrados = arquivosDoCodigo('src')
      .filter((a) => !/\.test\.|[\\/]__tests__[\\/]|report-handlers/.test(a))
      .flatMap((a) =>
        [...readFileSync(a, 'utf8').matchAll(link)]
          .map((m) => m[2])
          .filter((l) => !/^\/(ano|mês|kg|cab\.)$/.test(l)) // unidades, não endereços
          .filter(
            (l) =>
              !/\.(png|svg|webp|ico|js|json|css|jpg|xml|txt|pdf)|^\/(rest|auth|functions|storage)\//.test(
                l
              ) && !existe(l)
          )
          .map((l) => `${a}: ${l}`)
      );
    expect(quebrados).toEqual([]);
  });
});
