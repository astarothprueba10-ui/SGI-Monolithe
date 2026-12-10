import { FormEvent, useState } from 'react';
import {
    ArrowLeftIcon,
    LoaderCircleIcon,
    MailIcon,
    ShieldCheckIcon
} from 'lucide-react';
import { useNavigate } from 'react-router-dom';

import { ApiError, authApi } from '../lib/apiClient';
import { Alert } from '../components/ui/Feedback';
import { Button } from '../components/ui/Button';
import { FieldLabel, Input, Select } from '../components/ui/Field';


type ForgotPasswordResponse = { mensaje: string; enviado: boolean | null };
type TipoIdentificador = 'DNI' | 'CE' | 'PASAPORTE' | 'RUC' | 'CORREO';

const FORMATOS: Record<TipoIdentificador, RegExp> = {
    DNI: /^\d{8}$/,
    CE: /^[a-zA-Z0-9]{8,12}$/,
    PASAPORTE: /^[a-zA-Z0-9]{6,20}$/,
    RUC: /^\d{11}$/,
    CORREO: /^[a-zA-Z0-9_%+-]+(?:\.[a-zA-Z0-9_%+-]+)*@(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}$/
};
const LONGITUD: Record<TipoIdentificador, number> = {
    DNI: 8, CE: 12, PASAPORTE: 20, RUC: 11, CORREO: 120
};

function validarIdentificador(tipo: TipoIdentificador, valor: string): string | null {
    if (!valor) return tipo === 'CORREO' ? 'Ingresa tu correo electrónico.' : 'Ingresa tu número de documento.';
    if (valor.length > LONGITUD[tipo] || !FORMATOS[tipo].test(valor) ||
        (tipo === 'CORREO' && valor.split('@')[0].length > 64)) {
        return tipo === 'CORREO' ? 'Ingresa un correo electrónico válido.' : 'Formato incorrecto para ' + tipo + '.';
    }
    return null;
}

export function ForgotPassword() {

    const navigate = useNavigate();

    const [tipoIdentificador, setTipoIdentificador] = useState<TipoIdentificador>('DNI');

    const [usuario, setUsuario] =
        useState('');

    const [loading, setLoading] =
        useState(false);

    const [error, setError] =
        useState<string | null>(null);

    const [enviado, setEnviado] =
        useState(false);




    async function handleSubmit(
        event: FormEvent<HTMLFormElement>
    ) {

        event.preventDefault();

        if (loading) {
            return;
        }

        setError(null);

        const usuarioLimpio =
            usuario.trim();


        const errorFormato = validarIdentificador(tipoIdentificador, usuarioLimpio);
        if (errorFormato) {
            setError(errorFormato);
            return;
        }

        setLoading(true);

        try {

            const data =
                await authApi.post<ForgotPasswordResponse>(
                    '/forgot-password',
                    {
                        usuario: usuarioLimpio,
                        tipoIdentificador,
                        origen: 'BACKOFFICE'
                    }
                );


            if (data.enviado !== true) {
                setError(data.enviado === false ? data.mensaje : 'No pudimos confirmar el envío. Inténtalo nuevamente o contacta con Administración.');
                return;
            }
            setEnviado(true);

        } catch (error) {

            if (error instanceof ApiError) {

                setError(
                    error.message
                );

            } else {

                setError(
                    'No pudimos conectar con el servicio de autenticación. Inténtalo nuevamente.'
                );
            }

        } finally {

            setLoading(false);
        }
    }


    return (

        <div className="flex min-h-screen items-center justify-center bg-brand-50 px-4 py-10">

            <div className="w-full max-w-[430px]">


                <div className="mb-6 text-center">

                    <div className="mx-auto flex h-12 w-12 items-center justify-center rounded-xl bg-brand-800 text-white">

                        <ShieldCheckIcon className="h-6 w-6" />

                    </div>


                    <h1 className="mt-4 text-2xl font-semibold text-brand-900">

                        SIGI MONOLITHE

                    </h1>


                    <p className="mt-1 text-sm text-brand-400">

                        Recuperación de acceso

                    </p>

                </div>



                <div className="rounded-xl border border-brand-100 bg-white p-7 shadow-sm">


                    {!enviado ? (

                        <>

                            <div className="mb-6">

                                <div className="mb-3 flex h-10 w-10 items-center justify-center rounded-lg bg-brand-50 text-brand-800">

                                    <MailIcon className="h-5 w-5" />

                                </div>


                                <h2 className="text-lg font-semibold text-brand-900">

                                    ¿Olvidaste tu contraseña?

                                </h2>


                                <p className="mt-1 text-[13px] leading-relaxed text-brand-400">

                                    Ingresa tu número de documento o correo electrónico asociado a tu cuenta para recibir un enlace de recuperación.

                                </p>

                            </div>



                            {error ? (

                                <Alert
                                    tone="danger"
                                    title="No pudimos continuar"
                                    className="mb-5"
                                >

                                    {error}

                                </Alert>

                            ) : null}



                            <form
                                onSubmit={handleSubmit}
                                className="space-y-5"
                                noValidate
                            >

                                <div>

                                    <FieldLabel htmlFor="tipoIdentificadorRecuperacion">Tipo de identificación</FieldLabel>
                                    <Select
                                        id="tipoIdentificadorRecuperacion"
                                        value={tipoIdentificador}
                                        onChange={(event) => {
                                            setTipoIdentificador(event.target.value as TipoIdentificador);
                                            setUsuario('');
                                            setError(null);
                                        }}
                                        disabled={loading}
                                    >
                                        <option value="DNI">DNI</option>
                                        <option value="CE">Carné de extranjería</option>
                                        <option value="PASAPORTE">Pasaporte</option>
                                        <option value="RUC">RUC</option>
                                        <option value="CORREO">Correo electrónico</option>
                                    </Select>
                                    <div className="mt-3">
                                        <FieldLabel htmlFor="usuarioRecuperacion">
                                            {tipoIdentificador === 'CORREO' ? 'Correo electrónico' : 'Número de documento'}
                                        </FieldLabel>
                                        <Input
                                            id="usuarioRecuperacion"
                                            type={tipoIdentificador === 'CORREO' ? 'email' : 'text'}
                                            inputMode={tipoIdentificador === 'DNI' || tipoIdentificador === 'RUC' ? 'numeric' : undefined}
                                            value={usuario}
                                            onChange={(event) => {
                                                setUsuario(event.target.value);
                                                setError(null);
                                            }}
                                            maxLength={LONGITUD[tipoIdentificador]}
                                            autoComplete={tipoIdentificador === 'CORREO' ? 'email' : 'username'}
                                            placeholder={tipoIdentificador === 'CORREO' ? 'nombre@correo.com' : 'Ingresa tu ' + tipoIdentificador}
                                            disabled={loading}
                                        />
                                    </div>

                                </div>



                                <Button
                                    type="submit"
                                    variant="primary"
                                    className="w-full"
                                    disabled={loading}
                                >

                                    {loading ? (

                                        <span className="flex items-center gap-2">

                                            <LoaderCircleIcon className="h-4 w-4 animate-spin" />

                                            Enviando...

                                        </span>

                                    ) : (

                                        <span className="flex items-center gap-2">

                                            <MailIcon className="h-4 w-4" />

                                            Enviar correo de recuperación

                                        </span>

                                    )}

                                </Button>

                            </form>

                        </>

                    ) : (

                        <>

                            <div className="text-center">

                                <div className="mx-auto flex h-12 w-12 items-center justify-center rounded-full bg-brand-50 text-brand-800">

                                    <MailIcon className="h-6 w-6" />

                                </div>


                                <h2 className="mt-4 text-lg font-semibold text-brand-900">

                                    Revisa tu correo

                                </h2>


                                <p className="mt-2 text-[13px] leading-relaxed text-brand-400">
                                    Hemos enviado las instrucciones para restablecer tu contraseña al correo asociado a tu cuenta. Revisa también la carpeta de correo no deseado.
                                </p>

                            </div>

                        </>

                    )}



                    <button
                        type="button"
                        onClick={() =>
                            navigate('/login')
                        }
                        className="mx-auto mt-6 flex items-center gap-2 text-[13px] font-medium text-brand-700 hover:text-brand-900"
                    >

                        <ArrowLeftIcon className="h-4 w-4" />

                        Volver a iniciar sesión

                    </button>

                </div>

            </div>

        </div>
    );
}