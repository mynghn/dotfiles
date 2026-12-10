export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME=""  # the prompt is starship's
plugins=(git zsh-autosuggestions zsh-syntax-highlighting)  # syntax-highlighting must stay last
source "$ZSH/oh-my-zsh.sh"
command -v starship >/dev/null && eval "$(starship init zsh)"
