'use client';

/**
 * The consent screen for connecting an AI to an Oriva account. Shows who is asking (the app's name AND the address it
 * returns to, so a fake "Claude" is visible) and asks what it may do, each by its own name and none chosen beforehand:
 * read the owner's Business Agents plans (o-core#2185), and pass work between their AIs (the agent mailbox, o-core#2069),
 * with its role there. The owner also names it (an app may send a name that is not its own: Grok Bot sends "Cursor").
 */
import React, { useState } from 'react';
import { useRouter } from 'next/navigation';
import { Input, Text, XStack, YStack } from 'tamagui';

import { LOG_IN_RETURN_KEY } from '../../lib/signInReturn';

/** Remember this page (with its query), then open the log-in dialog; login returns here. */
function logInAndReturn(push: (href: string) => void): void {
  try {
    sessionStorage.setItem(LOG_IN_RETURN_KEY, window.location.pathname + window.location.search);
  } catch {
    /* lands on Pulse instead */
  }
  push('/login');
}

type Role = 'dispatcher' | 'worker';

type Props =
  | { state: 'invalid'; message: string }
  | { state: 'signed-out' | 'anonymous'; agentName: string }
  | {
      state: 'ready';
      agentName: string;
      returnHost: string;
      /** The return address proves who the app is (claude.ai). */
      verified: boolean;
      /** The app runs on this computer (a desktop app such as Grok Bot). */
      local: boolean;
      /** The signed-in account, masked. */
      account: string;
      /** The account has the Business Agents, so there are plans to read. */
      hasPlans: boolean;
      /** This app's connections the new one would take the place of: whatever its name, or only under the same name. */
      connected: Array<{ agentName: string; anyName: boolean; passesWork: boolean }>;
      request: { client_id: string; redirect_uri: string; code_challenge: string; state: string };
      /** Where the browser goes after Allow or Cancel; injectable because jsdom cannot replace location. */
      navigate?: (url: string) => void;
    };

const ROLES: Array<{ value: Role; title: string; body: string }> = [
  { value: 'dispatcher', title: 'Hands out work', body: 'Posts tasks for your other agents and reads their results.' },
  { value: 'worker', title: 'Does the work', body: 'Picks up tasks, reports results, and can leave notes.' },
];

function Choice({ kind, chosen, title, body, onPress, testID }: { kind: 'checkbox' | 'radio'; chosen: boolean; title: string; body: string; onPress: () => void; testID: string }) {
  return (
    <XStack
      tag="button"
      role={kind}
      aria-checked={chosen}
      onPress={onPress}
      backgroundColor={chosen ? '$selectedFill' : '$surface'}
      hoverStyle={{ backgroundColor: chosen ? '$selectedFillHover' : '$backgroundHover' }}
      borderColor={chosen ? '$colorAccent' : '$borderColor'}
      borderWidth={1}
      borderRadius={12}
      padding="$3"
      gap="$3"
      alignItems="flex-start"
      cursor="pointer"
      testID={testID}
    >
      <YStack aria-hidden width={22} height={22} flexShrink={0} marginTop={1} alignItems="center" justifyContent="center" borderRadius={kind === 'radio' ? 999 : 6} borderWidth={2} borderColor={chosen ? '$buttonPrimary' : '$textSecondary'} backgroundColor={chosen ? '$buttonPrimary' : 'transparent'}>
        {chosen ? <Text fontSize={13} lineHeight={16} fontWeight="700" color="$onButtonPrimary">{kind === 'radio' ? '●' : '✓'}</Text> : null}
      </YStack>
      <YStack flex={1} minWidth={0} gap="$1">
        <Text fontSize={16} fontWeight="700" textAlign="left" color={chosen ? '$onSelectedFill' : '$textPrimary'}>{title}</Text>
        <Text fontSize={15} textAlign="left" color="$textSecondary">{body}</Text>
      </YStack>
    </XStack>
  );
}

function Shell({ children }: { children: React.ReactNode }) {
  return (
    <YStack flex={1} style={{ minHeight: '100vh' }} backgroundColor="$background" alignItems="center" justifyContent="center" padding="$4">
      <YStack width="100%" maxWidth={480} backgroundColor="$surface" borderColor="$borderColor" borderWidth={1} borderRadius={16} padding="$5" gap="$4">
        {children}
      </YStack>
    </YStack>
  );
}

function PrimaryButton({ label, onPress, disabled, testID }: { label: string; onPress: () => void; disabled?: boolean; testID: string }) {
  return (
    <Text
      tag="button"
      role="button"
      onPress={disabled ? undefined : onPress}
      aria-disabled={disabled}
      fontSize={16}
      fontWeight="700"
      color="$onButtonPrimary"
      backgroundColor="$buttonPrimary"
      hoverStyle={{ backgroundColor: '$buttonPrimaryHover' }}
      borderWidth={0}
      borderRadius={999}
      paddingHorizontal={22}
      paddingVertical={12}
      textAlign="center"
      cursor={disabled ? 'default' : 'pointer'}
      opacity={disabled ? 0.6 : 1}
      testID={testID}
    >
      {label}
    </Text>
  );
}

export function ConsentClient(props: Props) {
  const router = useRouter();
  const [readPlans, setReadPlans] = useState(false);
  const [passWork, setPassWork] = useState(false);
  const [role, setRole] = useState<Role | null>(null);
  const [name, setName] = useState(props.state === 'ready' ? props.agentName : '');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  if (props.state === 'invalid') {
    return (
      <Shell>
        <Text fontSize={20} fontWeight="700" color="$textPrimary">This connection can’t go ahead</Text>
        <Text fontSize={16} color="$textSecondary" testID="consent-invalid">{props.message}</Text>
      </Shell>
    );
  }

  if (props.state !== 'ready') {
    return (
      <Shell>
        <Text fontSize={20} fontWeight="700" color="$textPrimary">Connect {props.agentName} to Oriva</Text>
        <Text fontSize={16} color="$textSecondary">
          {props.state === 'signed-out'
            ? 'Log in to your Oriva account to continue. You’ll come straight back here.'
            : 'Add an email to your Oriva account first, so your agents connect to an account you can get back into.'}
        </Text>
        {props.state === 'signed-out' && <PrimaryButton label="Log in" onPress={() => logInAndReturn(router.push)} testID="consent-log-in" />}
      </Shell>
    );
  }

  async function decide(decision: 'allow' | 'deny') {
    if (busy) return;
    if (decision === 'allow' && !readPlans && !passWork) {
      setError('Choose what it may do.');
      return;
    }
    if (decision === 'allow' && passWork && !role) {
      setError('Choose whether it hands out work or does the work.');
      return;
    }
    if (decision === 'allow' && !name.trim()) {
      setError('Give it a name.');
      return;
    }
    setBusy(true);
    setError(null);
    try {
      const res = await fetch('/api/mailbox/oauth/approve', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ ...(props as Extract<Props, { state: 'ready' }>).request, role: passWork ? role : 'reader', can_read_plans: readPlans, decision, name: name.trim() }),
      });
      const body = (await res.json().catch(() => ({}))) as { redirectTo?: string; error?: string };
      if (!res.ok || !body.redirectTo) throw new Error(body.error || 'Something went wrong. Try again.');
      const go = (props as Extract<Props, { state: 'ready' }>).navigate ?? ((url: string) => window.location.assign(url));
      go(body.redirectTo);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Something went wrong. Try again.');
      setBusy(false);
    }
  }

  const typed = name.trim().toLowerCase();
  const replaces = props.connected.filter((c) => c.anyName || c.agentName.trim().toLowerCase() === typed);

  return (
    <Shell>
      <YStack gap="$2">
        <Text fontSize={20} fontWeight="700" color="$textPrimary" testID="consent-title">
          Connect {props.agentName} to Oriva
        </Text>
        <Text fontSize={15} color="$textSecondary" testID="consent-return-host">
          {props.local ? (
            <>It will return to an app on this computer (<Text fontWeight="700" color="$textPrimary">{props.returnHost}</Text>). Only continue if you just pressed Connect in that app.</>
          ) : (
            <>It will return to <Text fontWeight="700" color="$textPrimary">{props.returnHost}</Text>. Only continue if that is the app you are using.</>
          )}
        </Text>
        {!props.verified && !props.local ? (
          <Text fontSize={15} fontWeight="700" color="$textWarning" testID="consent-unverified">
            Unverified app: Oriva cannot confirm who made it. Anyone can give an app any name.
          </Text>
        ) : null}
        <Text fontSize={14} color="$textSecondary" testID="consent-account">
          Connecting to {props.account}.
        </Text>
      </YStack>

      <YStack gap="$2" role="group" aria-label="What may it do?">
        <Text fontSize={16} fontWeight="700" color="$textPrimary">What may it do?</Text>
        {props.hasPlans ? (
          <Choice
            kind="checkbox"
            chosen={readPlans}
            title="Read my plans"
            body="Your Business Agents projects: what you have approved, what is still a draft, and the notes behind them. It cannot change anything."
            onPress={() => {
              setReadPlans((v) => !v);
              setError(null);
            }}
            testID="consent-read-plans"
          />
        ) : null}
        <Choice
          kind="checkbox"
          chosen={passWork}
          title="Pass work between my AIs"
          body="Send tasks to, or take tasks from, your other connected AIs."
          onPress={() => {
            setPassWork((v) => !v);
            setError(null);
          }}
          testID="consent-pass-work"
        />
        {passWork ? (
          <YStack gap="$2" paddingLeft="$4">
            <YStack gap="$2" role="radiogroup" aria-label="Which part does it take?">
              {ROLES.map((r) => (
                <Choice
                  key={r.value}
                  kind="radio"
                  chosen={role === r.value}
                  title={r.title}
                  body={r.body}
                  onPress={() => {
                    setRole(r.value);
                    setError(null);
                  }}
                  testID={`consent-role-${r.value}`}
                />
              ))}
            </YStack>
            <Text fontSize={14} color="$textSecondary">
              Messages are encrypted with keys Oriva does not keep, so Oriva staff cannot read them from the database, and each is deleted after it is read.{readPlans ? ' An AI that can read your plans cannot be shared into a project with another company.' : ' If you share it into a project with another company, that company’s AI provider also reads what it sends to their agents.'}
            </Text>
          </YStack>
        ) : null}
      </YStack>

      <YStack gap="$2">
        <Text fontSize={16} fontWeight="700" color="$textPrimary">Name</Text>
        <Input
          value={name}
          onChangeText={(v: string) => {
            setName(v);
            setError(null);
          }}
          maxLength={100}
          aria-label="Name for this AI"
          fontSize={16}
          color="$textPrimary"
          backgroundColor="$surface"
          borderColor="$borderColor"
          testID="consent-name"
        />
        <Text fontSize={14} color="$textSecondary">
          This is how you will see it in Settings, and how your other AIs find it. Change it if the app sent the wrong one: Grok Bot, for example, arrives as Cursor.
        </Text>
        {replaces.length ? (
          <Text fontSize={14} fontWeight="700" color="$textPrimary" testID="consent-replaces">
            This takes the place of {replaces.map((c) => c.agentName).join(', ')}, which you connected before.{replaces.some((c) => c.anyName) ? '' : ' To keep both, give this one another name.'}
            {replaces.some((c) => c.passesWork) ? ' The earlier one stops at once: messages still waiting for it are lost, and it leaves any project it was shared into. To go on passing work, choose that above.' : ''}
          </Text>
        ) : null}
      </YStack>

      <Text fontSize={14} color="$textSecondary" testID="consent-who-reads">
        The company behind this AI will see what it reads.{readPlans ? ' Plans are not sealed the way messages are: Oriva reads them from your account to answer it.' : ''} You can stop it at any time in Settings, under AI agents.
      </Text>

      {error && <Text fontSize={15} color="$textDanger" role="alert" testID="consent-error">{error}</Text>}

      <XStack gap="$3" justifyContent="flex-end" flexWrap="wrap">
        <Text
          tag="button"
          role="button"
          onPress={() => decide('deny')}
          fontSize={16}
          fontWeight="600"
          color="$textPrimary"
          backgroundColor="transparent"
          borderWidth={1}
          borderColor="$borderColor"
          borderRadius={999}
          paddingHorizontal={22}
          paddingVertical={12}
          cursor="pointer"
          testID="consent-cancel"
        >
          Cancel
        </Text>
        <PrimaryButton label={busy ? 'Connecting…' : 'Allow'} onPress={() => decide('allow')} disabled={busy} testID="consent-allow" />
      </XStack>
    </Shell>
  );
}
