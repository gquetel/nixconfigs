let
  lujUrl = "https://inference.luj.fr/v1";
in
{
  luj = {
    deepseek = {
      url = lujUrl;
      model = "deepseek-v4.1-flash";
    };
    embedding = {
      url = lujUrl;
      model = "qwen3-embedding-4b";
    };
    reranker = {
      url = lujUrl;
      model = "qwen3-reranker-4b";
    };
  };
  mistral = {
    flash = {
      url = "https://api.mistral.ai/v1";
      model = "mistral-5-flash";
    };
  };
}
