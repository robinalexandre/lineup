/**
 * The ports a session's programs listen on, above its transcript (docs/hub-api.md §8.15): the
 * program's name and port, "Open" at the address the user set on that computer (never through the
 * hub), and "Stop" after a confirmation. Stop is a trusted device's write: a browser does its
 * live passkey check first. It shows nothing while the computer reports none; a server with no
 * address says why.
 */

import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { getDevServers, isStopping, stopDevServer, type DevServer } from '../../api/devServers';
import { hub } from '../../api/hub';
import { ConfirmDialog } from '../../design/Dialog';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { useToast } from '../../shared/toast';
import { devServersCopy } from './devServersCopy';
import { livePoll } from './queries';
import { remoteErrorText } from './remote/model';
import { trusted } from './remote/queries';
import './devServers.css';

const POLL_MS = 10_000;

export function DevServersStrip({ sessionId }: { sessionId: string }) {
  const copy = devServersCopy;
  const key = ['sessions', 'dev-servers', sessionId] as const;
  const queryClient = useQueryClient();
  const toast = useToast();
  const [stopping, setStopping] = useState<DevServer | null>(null);
  const query = useQuery({
    queryKey: key,
    queryFn: ({ signal }) => getDevServers(hub, sessionId, signal),
    refetchInterval: livePoll() === false ? false : POLL_MS,
    staleTime: 5_000,
  });
  const stop = useMutation({
    mutationFn: (port: number) => trusted(() => stopDevServer(hub, sessionId, port)),
    onSuccess: () => {
      toast.show({ text: copy.stopped });
      void queryClient.invalidateQueries({ queryKey: key });
    },
    onError: (error) => toast.show({ text: remoteErrorText(error) }),
  });
  const servers = query.data?.servers ?? [];
  if (servers.length === 0) return null;
  return (
    <section className="dev-servers" aria-label={copy.label}>
      <ul className="dev-servers__list">
        {servers.map((server) => (
          <li key={server.port} className="dev-servers__row">
            <span className="dev-servers__main">
              <span className="t-footnote t-mono" data-hub-content>
                {[server.process, `localhost:${server.port}`].filter(Boolean).join(' · ')}
              </span>
              <span className="t-footnote t-secondary dev-servers__detail" data-hub-content>
                {server.url ?? (server.openBlocked === 'local_only' ? copy.local : copy.noAddress)}
              </span>
            </span>
            {server.url ? (
              <a className="button button--plain" href={server.url} target="_blank" rel="noopener noreferrer">
                {copy.open}
              </a>
            ) : null}
            <PendingButton
              className="button--plain"
              pending={isStopping(server)}
              expecting="seconds"
              disabled={stop.isPending && !isStopping(server)}
              onClick={() => setStopping(server)}
            >
              {isStopping(server) ? copy.stopping : copy.stop}
            </PendingButton>
          </li>
        ))}
      </ul>
      {stopping ? (
        <ConfirmDialog
          title={copy.confirmTitle(stopping.port)}
          message={copy.confirmMessage}
          confirm={copy.stop}
          cancel={commonCopy.cancel}
          onCancel={() => setStopping(null)}
          onConfirm={() => {
            const { port } = stopping;
            setStopping(null);
            stop.mutate(port);
          }}
        />
      ) : null}
    </section>
  );
}
