export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME=""  # the prompt is starship's
plugins=(git zsh-syntax-highlighting zsh-autosuggestions fast-syntax-highlighting)
source "$ZSH/oh-my-zsh.sh"
command -v starship >/dev/null && eval "$(starship init zsh)"
