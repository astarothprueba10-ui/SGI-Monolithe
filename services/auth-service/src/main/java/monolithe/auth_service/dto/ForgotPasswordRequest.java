package monolithe.auth_service.dto;

import java.util.Locale;

import jakarta.validation.constraints.AssertTrue;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import lombok.Getter;
import lombok.NoArgsConstructor;
import lombok.Setter;

@Getter
@Setter
@NoArgsConstructor
public class ForgotPasswordRequest {

    @NotBlank(message = "El usuario es obligatorio")
    @Size(max = 120, message = "El usuario no debe exceder 120 caracteres")
    @Pattern(
            regexp = "^(?:[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}|[a-zA-Z0-9._-]{3,120})$",
            message = "Ingresa un usuario v\u00e1lido"
    )
    private String usuario;

    @NotBlank(message = "El origen es obligatorio")
    @Pattern(
            regexp = "^(BACKOFFICE|PORTAL_CLIENTE)$",
            message = "El origen debe ser BACKOFFICE o PORTAL_CLIENTE"
    )
    private String origen;

    @Size(max = 12)
    private String tipoIdentificador;

    @AssertTrue(message = "Ingresa un número de documento o correo electrónico con formato válido")
    public boolean isIdentificadorValido() {
        if (!"BACKOFFICE".equals(origen)) return true;
        if (usuario == null || usuario.length() > 120) return false;
        String tipo = tipoIdentificador == null
                ? (usuario.contains("@") ? "CORREO" : "DNI") : tipoIdentificador;
        return switch (tipo) {
            case "DNI" -> usuario.matches("[0-9]{8}");
            case "CE" -> usuario.matches("[a-zA-Z0-9]{8,12}");
            case "PASAPORTE" -> usuario.matches("[a-zA-Z0-9]{6,20}");
            case "RUC" -> usuario.matches("[0-9]{11}");
            case "CORREO" -> usuario.indexOf('@') > 0 && usuario.indexOf('@') <= 64
                    && usuario.matches("[a-zA-Z0-9_%+-]+(?:\\.[a-zA-Z0-9_%+-]+)*@(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\\.)+[a-zA-Z]{2,63}");
            default -> false;
        };
    }

    public void setUsuario(String usuario) {
        this.usuario = usuario != null ? usuario.trim().toLowerCase(Locale.ROOT) : null;
    }
}