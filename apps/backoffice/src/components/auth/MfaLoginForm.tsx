import { useEffect, useRef, useState, type Dispatch, type FormEvent, type SetStateAction } from 'react';
import { ShieldCheck, Smartphone, KeyRound, Mail, Info, Check, Copy, ArrowLeft, LockKeyhole, AlertCircle } from 'lucide-react';
import { ApiError } from '../../lib/apiClient';
import { prepareMfa, verifyMfa, requestMfaInvitation, type MfaChallenge, type MfaEnrollment, type MfaLoginSession } from '../../lib/mfaLogin';

interface Props {
    challenge: MfaChallenge;
    onSuccess: (session: MfaLoginSession) => Promise<void>;
    onRestart: (message?: string) => void;
}

const COPY = {
    ACTIVACION: ['Activa la verificación en dos pasos', 'Ingresa el código de activación que recibiste de Monolithe.'],
    CODIGO: ['Verificación en dos pasos', 'Abre tu aplicación autenticadora e ingresa el código de Monolithe.'],
    RECUPERACION: ['Recupera tu autenticador', 'Ingresa el código de recuperación que guardaste para vincular un dispositivo nuevo.'],
    VINCULACION: ['Vincula tu aplicación autenticadora', 'Escanea el QR con Google Authenticator u otra app compatible.']
} as const;

type Phase = keyof typeof COPY;
type Flow = {
    enrollment: MfaEnrollment | null;
    recovering: boolean;
    saved: boolean;
    rememberDevice: boolean;
    code: string;
    busy: boolean;
    error: string;
    invitationSending: boolean;
    invitationStatus: string;
    invitationError: string;
};
type Update = Dispatch<SetStateAction<Flow>>;
const INITIAL: Flow = { enrollment: null, recovering: false, saved: false, rememberDevice: false, code: '', busy: false, error: '', invitationSending: false, invitationStatus: '', invitationError: '' };

function EnrollmentDetails({ enrollment, saved, setSaved }: {
    enrollment: MfaEnrollment; saved: boolean; setSaved: (saved: boolean) => void;
}) {
    return (
        <div className="space-y-3">
            <img src={enrollment.qr} alt="Código QR para configurar el autenticador de Monolithe"
                width={176} height={176} className="mx-auto h-44 w-44 max-w-full rounded-lg border border-brand-200" />
            <details className="text-sm text-brand-600">
                <summary className="cursor-pointer font-medium">Ingresar la clave manualmente</summary>
                <p className="mt-2">Selecciona un código basado en tiempo y usa esta clave.</p>
                <code className="mt-1 block select-all break-all text-xs text-brand-900">{enrollment.claveManual}</code>
            </details>
            <RecoveryCode code={enrollment.codigoRecuperacion} saved={saved} setSaved={setSaved} />
        </div>
    );
}

function RecoveryCode({ code, saved, setSaved }: { code: string; saved: boolean; setSaved: (saved: boolean) => void }) {
    const [copied, setCopied] = useState(false);
    async function copiar() {
        try { await navigator.clipboard.writeText(code); setCopied(true); }
        catch { setCopied(false); }
    }
    return (
        <div className="space-y-3 rounded-xl border border-emerald-200 bg-emerald-50/70 p-4 text-sm">
            <p className="flex items-center gap-2 font-semibold text-emerald-900"><KeyRound size={18} aria-hidden="true"/> Código de recuperación</p>
            <div className="rounded-lg border border-emerald-200 bg-white p-3">
                <code className="block select-all break-all font-mono text-sm font-semibold text-brand-900">{code}</code>
                <button type="button" onClick={() => void copiar()} className="mt-2 inline-flex min-h-9 items-center gap-2 text-sm font-semibold text-emerald-800 hover:underline">
                    {copied ? <Check size={15}/> : <Copy size={15}/>} {copied ? 'Copiado' : 'Copiar código'}
                </button>
            </div>
            <p className="text-emerald-900">Guárdalo en un lugar seguro. Al completar la vinculación intentaremos enviar una copia a tu correo principal verificado. No dependas únicamente del correo.</p>
            <label className="flex items-start gap-2 text-brand-900">
                <input type="checkbox" checked={saved} onChange={event => setSaved(event.target.checked)}
                    className="mt-1 h-5 w-5 shrink-0 rounded accent-emerald-700" />
                Guardé mi código de recuperación
            </label>
        </div>
    );
}

function CodeField({ phase, flow, update }: { phase: Phase; flow: Flow; update: Update }) {
    const otp = isOtp(phase);
    const input = useRef<HTMLInputElement>(null);
    const label = otp ? 'Código del autenticador' : phase === 'ACTIVACION' ? 'Código de activación' : 'Código de recuperación';
    useEffect(() => { input.current?.focus(); }, [phase]);

    return (
        <div>
            <label htmlFor="mfa-codigo" className="mb-1.5 block text-sm font-medium text-brand-900">{label}</label>
            <input id="mfa-codigo" ref={input} type="text" value={flow.code} disabled={flow.busy}
                inputMode={otp ? 'numeric' : 'text'} autoComplete={otp ? 'one-time-code' : 'off'}
                autoCapitalize="none" spellCheck={false} maxLength={otp ? 6 : 48}
                aria-invalid={Boolean(flow.error)} aria-describedby={flow.error ? 'mfa-error' : undefined}
                onChange={event => changeCode(event.target.value, otp, update)}
                className={`h-14 w-full rounded-xl border bg-slate-50 px-3 text-brand-900 shadow-sm transition focus:bg-white focus:outline-none focus:ring-2 focus:ring-sky-500/40 ${otp ? 'text-center font-mono text-2xl tracking-[0.28em]' : 'font-mono text-sm'} ${flow.error ? 'border-rose-400' : 'border-slate-200'}`} />
            {flow.error && <p id="mfa-error" role="alert" className="mt-2 flex items-start gap-2 rounded-lg border border-rose-200 bg-rose-50 p-3 text-sm text-rose-800"><AlertCircle size={17} className="shrink-0"/>{flow.error}</p>}
        </div>
    );
}

function isOtp(phase: Phase) {
    return phase === 'CODIGO' || phase === 'VINCULACION';
}

function changeCode(value: string, otp: boolean, update: Update) {
    const code = otp ? value.replace(/[^0-9]/g, '').slice(0, 6) : value;
    update(flow => ({ ...flow, code }));
}

function canSubmit(flow: Flow, phase: Phase) {
    if (flow.busy || (flow.enrollment && !flow.saved)) return false;
    return isOtp(phase) ? /^[0-9]{6}$/.test(flow.code) : flow.code.trim().length > 0;
}

async function submitMfa(props: Props, flow: Flow, phase: Phase, update: Update) {
    if (!canSubmit(flow, phase)) return;
    update(current => ({ ...current, busy: true, error: '' }));
    try {
        const reto = flow.enrollment?.reto ?? props.challenge.reto;
        if (isOtp(phase)) await props.onSuccess(await verifyMfa(reto, flow.code, flow.rememberDevice, flow.enrollment?.codigoRecuperacion));
        else {
            const enrollment = await prepareMfa(reto, flow.code.trim());
            update(current => ({ ...current, enrollment, code: '' }));
        }
    } catch (problem) {
        if (problem instanceof ApiError && problem.status === 401) props.onRestart(problem.message);
        else {
            const error = problem instanceof ApiError ? problem.message : 'No pudimos verificar el código. Inténtalo nuevamente.';
            update(current => ({ ...current, error }));
        }
    } finally {
        update(current => ({ ...current, busy: false }));
    }
}

/** Envío explícito: no repite correos automáticamente al reabrir una pantalla. */
function ActivationEmail({ props, flow, update }: { props: Props; flow: Flow; update: Update }) {
    async function send() {
        if (flow.invitationSending || flow.busy) return;
        update(current => ({ ...current, invitationSending: true, invitationError: '', invitationStatus: '' }));
        try {
            const result = await requestMfaInvitation(props.challenge.reto);
            update(current => ({ ...current, invitationStatus: result.mensaje }));
        } catch (problem) {
            if (problem instanceof ApiError && problem.status === 401) props.onRestart(problem.message);
            else update(current => ({ ...current, invitationError: problem instanceof ApiError
                ? problem.message : 'No fue posible enviar la invitación. Inténtalo nuevamente.' }));
        } finally {
            update(current => ({ ...current, invitationSending: false }));
        }
    }
    return (
        <section className="space-y-3 rounded-xl border border-sky-200 bg-sky-50 p-4 text-sm">
            <p className="flex items-center gap-2 font-semibold text-sky-950"><Mail size={18} className="shrink-0"/> ¿Todavía no tienes tu código de activación?</p>
            <p className="text-brand-700">
                Te lo enviaremos al correo principal registrado en tu cuenta.
                Al introducirlo, verificaremos que tienes acceso a ese correo.
                El código dura 24 horas. Revisa también la carpeta de spam.
            </p>
            <button type="button" disabled={flow.invitationSending || flow.busy} onClick={() => void send()}
                className="min-h-11 w-full rounded-lg bg-sky-700 px-3 py-2 font-semibold text-white hover:bg-sky-800 disabled:opacity-60">
                {flow.invitationSending ? 'Enviando…' : flow.invitationStatus ? 'Volver a solicitar invitación' : 'Enviar código a mi correo'}
            </button>
            {flow.invitationStatus && <p role="status" className="rounded-lg bg-emerald-50 p-3 font-medium text-emerald-800">{flow.invitationStatus}</p>}
            {flow.invitationError && <p role="alert" className="rounded-lg bg-rose-50 p-3 text-rose-800">{flow.invitationError}</p>}
            <p className="text-xs text-brand-600">
                Si no tienes un correo registrado o no puedes acceder a él, contacta a administración.
                Este paso de inicio de sesión caduca en 5 minutos; puedes volver a iniciar sesión con el mismo código recibido.
            </p>
        </section>
    );
}

function RememberDevice({ flow, update }: { flow: Flow; update: Update }) {
    return (
        <label className="flex cursor-pointer items-center gap-3 rounded-xl border border-slate-200 bg-slate-50 p-3 text-sm text-brand-800 transition hover:border-sky-300">
            <span className="relative shrink-0">
                <input type="checkbox" checked={flow.rememberDevice} disabled={flow.busy}
                    onChange={event => update(current => ({ ...current, rememberDevice: event.target.checked }))}
                    className="peer absolute inset-0 h-full w-full cursor-pointer opacity-0" />
                <span aria-hidden="true" className="block h-6 w-11 rounded-full bg-slate-300 transition peer-checked:bg-emerald-600 peer-focus-visible:ring-2 peer-focus-visible:ring-sky-500 peer-disabled:opacity-50"/>
                <span aria-hidden="true" className="pointer-events-none absolute left-1 top-1 h-4 w-4 rounded-full bg-white shadow transition-transform peer-checked:translate-x-5"/>
            </span>
            <span className="min-w-0 flex-1">
                <span className="block font-semibold">Recordar en este equipo por todo el día</span>
                <span className="mt-1 block text-xs leading-relaxed text-slate-500">Hasta la medianoche de Perú. Actívalo únicamente en un equipo de confianza.</span>
            </span>
        </label>
    );
}

function LoginActions({ props, flow, phase, update }: { props: Props; flow: Flow; phase: Phase; update: Update }) {
    return (
        <>
            {isOtp(phase) && <RememberDevice flow={flow} update={update} />}
            <button type="submit" disabled={!canSubmit(flow, phase)}
                className="flex min-h-12 w-full items-center justify-center gap-2 rounded-xl bg-brand-800 px-4 py-3 text-sm font-semibold text-white shadow-sm transition hover:bg-brand-700 disabled:bg-slate-400 disabled:shadow-none">
                <LockKeyhole size={17} aria-hidden="true"/>{flow.busy ? 'Verificando…' : isOtp(phase) ? 'Verificar e ingresar' : 'Continuar'}
            </button>
            <div className="flex flex-wrap justify-between gap-x-4 gap-y-2 text-sm font-medium text-brand-700">
                <button type="button" disabled={flow.busy} onClick={() => props.onRestart()} className="inline-flex min-h-10 items-center gap-1 hover:underline">
                    <ArrowLeft size={15} aria-hidden="true"/> Volver al inicio
                </button>
                {props.challenge.paso === 'CODIGO' && !flow.enrollment && (
                    <button type="button" disabled={flow.busy} className="min-h-10 hover:underline"
                        onClick={() => update(current => ({ ...current, recovering: !current.recovering, code: '', error: '' }))}>
                        {flow.recovering ? 'Usar mi autenticador' : 'Usar código de recuperación'}
                    </button>
                )}
            </div>
        </>
    );
}

/** Solicita el segundo factor y conserva el reto y las claves únicamente en memoria. */
export function MfaLoginForm(props: Props) {
    const [flow, update] = useState<Flow>(INITIAL);
    const phase = flow.enrollment ? 'VINCULACION' : flow.recovering ? 'RECUPERACION' : props.challenge.paso;
    const [title, description] = COPY[phase];
    function handleSubmit(event: FormEvent<HTMLFormElement>) {
        event.preventDefault();
        void submitMfa(props, flow, phase, update);
    }
    return (
        <form onSubmit={handleSubmit} className="space-y-4" noValidate>
            <div className="space-y-2">
                <div className="flex items-center gap-3">
                    <div className="flex h-12 w-12 shrink-0 items-center justify-center rounded-xl bg-gradient-to-br from-sky-100 to-emerald-100 text-sky-800">
                        {phase === 'CODIGO' ? <ShieldCheck size={25}/> : phase === 'VINCULACION' ? <Smartphone size={25}/> : <KeyRound size={25}/>}
                    </div>
                    <div><p className="text-[11px] font-bold uppercase tracking-wider text-emerald-700">Acceso protegido</p>
                        <p className="text-xs text-slate-500">Paso 2 de 2 · Seguridad de tu cuenta</p></div>
                </div>
                <h2 className="text-xl font-semibold tracking-tight text-brand-900">{title}</h2>
                <p className="text-sm leading-relaxed text-slate-600">{description}</p>
            </div>
            {flow.enrollment && <EnrollmentDetails enrollment={flow.enrollment} saved={flow.saved}
                setSaved={saved => update(current => ({ ...current, saved }))} />}
            {phase === 'ACTIVACION' && <ActivationEmail props={props} flow={flow} update={update} />}
            <CodeField phase={phase} flow={flow} update={update} />
            {phase === 'CODIGO' && <div className="flex items-start gap-2 rounded-xl border border-sky-100 bg-sky-50/80 p-3 text-xs leading-relaxed text-sky-950"><Info size={17} className="shrink-0"/><p><strong>¿Perdiste tu autenticador?</strong> Usa tu código de recuperación. Si tampoco lo tienes, contacta a Administración para verificar tu identidad.</p></div>}
            <LoginActions props={props} flow={flow} phase={phase} update={update} />
        </form>
    );
}
