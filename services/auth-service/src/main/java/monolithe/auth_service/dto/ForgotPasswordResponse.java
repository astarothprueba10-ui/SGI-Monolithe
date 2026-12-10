package monolithe.auth_service.dto;

public record ForgotPasswordResponse(
        String mensaje,
        String correoEnmascarado,
        Boolean enviado) {
    public ForgotPasswordResponse(String mensaje, String correoEnmascarado) {
        this(mensaje, correoEnmascarado, null);
    }
}
