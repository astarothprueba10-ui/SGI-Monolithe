package monolithe.auth_service.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

/** Prueba de posesión asociada al reto temporal de inicio de sesión. */
public record MfaCodeRequest(
        @NotBlank @Pattern(regexp = "[A-Za-z0-9_-]{43}") String reto,
        @NotBlank @Size(max = 48) String codigo,
        Boolean recordarDispositivo,
        @Size(max = 48) String codigoRespaldo) {

    /** El equipo solo se recuerda cuando la solicitud lo pide explícitamente. */
    public MfaCodeRequest {
        recordarDispositivo = Boolean.TRUE.equals(recordarDispositivo);
    }

    public MfaCodeRequest(String reto, String codigo) {
        this(reto, codigo, false, null);
    }

    public MfaCodeRequest(String reto, String codigo, Boolean recordarDispositivo) {
        this(reto, codigo, recordarDispositivo, null);
    }

    @Override
    public String toString() {
        return "MfaCodeRequest[datos omitidos]";
    }
}
