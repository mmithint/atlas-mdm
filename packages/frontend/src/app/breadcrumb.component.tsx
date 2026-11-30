import { ChevronRight } from 'lucide-react';

import { hrefFor } from './router';
import type { Crumb } from './routes';

/**
 * Where the page sits, at the top of every page: Home, the pages it hangs under, then the page itself.
 * Every step but the last is a link; the last one names the page you are on (`aria-current`).
 */
export function Breadcrumb({ trail }: { trail: readonly Crumb[] }) {
  return (
    <nav aria-label="Breadcrumb" className="min-w-0">
      <ol className="flex min-w-0 items-center gap-100 text-200 leading-200 text-muted-foreground">
        {trail.map(({ route, path }, index) => {
          const isLast = index === trail.length - 1;
          return (
            <li key={route.id} className="flex min-w-0 items-center gap-100">
              {index > 0 ? <ChevronRight aria-hidden="true" className="icon-size-100 shrink-0" /> : null}
              {isLast ? (
                <span aria-current="page" className="truncate font-medium text-foreground">
                  {route.title}
                </span>
              ) : path !== null ? (
                <a
                  href={hrefFor(path)}
                  className="truncate rounded-sm hover:text-foreground hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring"
                >
                  {route.title}
                </a>
              ) : (
                <span className="truncate">{route.title}</span>
              )}
            </li>
          );
        })}
      </ol>
    </nav>
  );
}
